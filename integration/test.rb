# frozen_string_literal: true

# Runs inside the Allure image, so Ruby is available without adding a host
# prerequisite. The temporary container remains usable while the Allure server
# itself is stopped for the outage scenario.
require "json"
require "net/http"
require "uri"
require "time"

Response = Data.define(:code, :body, :headers)

class IntegrationTest
  STATE_PATH = "/work/state.json"
  WANDERER = ENV.fetch("WANDERER_URL", "http://wanderer:8090")
  ALLURE = ENV.fetch("ALLURE_URL", "http://allure:3000")
  GOOD_URL = "http://allure:3000"
  REJECTED_URL = "http://allure-rejected:3000"
  SUPER_EMAIL = "admin@example.test"
  SUPER_PASSWORD = "integration-superuser-password"
  USER_EMAIL = "member@example.test"
  USER_PASSWORD = "integration-member-password"

  def initialize
    @state = read_state
  end

  def read_state
    File.exist?(STATE_PATH) ? JSON.parse(File.read(STATE_PATH)) : {}
  end

  def write_state
    File.write(STATE_PATH, JSON.pretty_generate(@state))
    File.chmod(0o600, STATE_PATH)
  end

  def assert(condition, message)
    raise "ASSERTION FAILED: #{message}" unless condition
  end

  def request(method, base, path, token: nil, payload: nil, headers: {}, body: nil)
    uri = URI.join(base, path)
    http = Net::HTTP.new(uri.host, uri.port, nil)
    http.open_timeout = 15
    http.read_timeout = 120
    klass = Net::HTTP.const_get(method.capitalize)
    req = klass.new(uri)
    req["Authorization"] = "Bearer #{token}" if token
    headers.each { |name, value| req[name] = value }
    unless body.nil?
      req.body = body
    end
    unless payload.nil?
      req["Content-Type"] = "application/json"
      req.body = JSON.generate(payload)
    end
    response = http.request(req)
    Response.new(response.code.to_i, response.body.to_s, response.to_hash)
  end

  def api(method, path, token:, payload: nil, expected: [200], base: WANDERER, headers: {})
    response = request(method, base, path, token:, payload:, headers:)
    return response if expected.include?(response.code) && block_given?

    unless expected.include?(response.code)
      raise "#{method} #{path} returned HTTP #{response.code}: #{response.body[0, 1_200]}"
    end
    return {} if response.body.empty?

    begin
      JSON.parse(response.body)
    rescue JSON::ParserError => e
      raise "#{method} #{path} returned invalid JSON: #{e.message}"
    end
  end

  def run_allure(action, total: nil, route_id: nil)
    env = { "IT_ACTION" => action, "ROUTE_COUNT" => ENV.fetch("ROUTE_COUNT", "55") }
    env["IT_TOTAL"] = total.to_s if total
    env["IT_ROUTE_ID"] = route_id if route_id
    env["IT_SCOPES"] = @pending_scopes if @pending_scopes
    success = system(env, "bin/rails", "runner", "/integration/allure_runner.rb")
    raise "Allure runner #{action} failed" unless success

    @state = read_state
  end

  def issue_token(scopes)
    @pending_scopes = scopes.join(",")
    run_allure("issue")
  ensure
    @pending_scopes = nil
  end

  def setup_wanderer
    auth = api("POST", "/api/collections/_superusers/auth-with-password", token: nil,
               payload: { "identity" => SUPER_EMAIL, "password" => SUPER_PASSWORD })
    @state["super_token"] = auth.fetch("token")
    user = api("POST", "/api/collections/users/records", token: @state["super_token"], payload: {
      "email" => USER_EMAIL,
      "username" => "integration",
      "password" => USER_PASSWORD,
      "passwordConfirm" => USER_PASSWORD,
      "verified" => true
    })
    @state["user_id"] = user.fetch("id")
    auth = api("POST", "/api/collections/users/auth-with-password", token: nil,
               payload: { "identity" => USER_EMAIL, "password" => USER_PASSWORD })
    @state["user_token"] = auth.fetch("token")

    plugins = api("GET", "/plugins", token: @state["user_token"])
    plugin = plugins.fetch("items").find { |item| item["id"] == "allure" }
    assert(plugin && plugin["status"] == "available", "Allure plugin was not discovered: #{plugin&.slice('status', 'error')}")
    installed = all_records("installed_plugins").find { |item| item["plugin_id"] == "allure" }
    assert(installed, "installed_plugins has no Allure record")
    @state["installed_id"] = installed.fetch("id")

    instance = api("POST", "/api/collections/plugin_instances/records", token: @state["user_token"], payload: {
      "user" => @state["user_id"],
      "plugin_id" => "allure",
      "enabled" => true,
      "auth" => { "token" => @state.fetch("token").fetch("secret") },
      "config" => { "plugin" => {}, "host" => {} }
    })
    @state["instance_id"] = instance.fetch("id")
    save_settings # Deliberately before the administrator sets any address.
    write_state
    puts "Wanderer user and plugin instance ready; user settings saved before administrator configuration"
  end

  def all_records(collection)
    records = []
    page = 1
    loop do
      query = URI.encode_www_form("page" => page, "perPage" => 200)
      result = api("GET", "/api/collections/#{collection}/records?#{query}", token: @state["super_token"])
      records.concat(result.fetch("items"))
      break if records.length >= result.fetch("totalItems").to_i || result.fetch("items").empty?

      page += 1
    end
    records
  end

  def instance
    api("GET", "/api/collections/plugin_instances/records/#{@state.fetch('instance_id')}",
        token: @state["super_token"])
  end

  def save_settings
    api("PATCH", "/api/collections/plugin_instances/records/#{@state.fetch('instance_id')}",
        token: @state["user_token"], payload: {
          "enabled" => true,
          "auth" => { "token" => "" },
          "config" => {
            "plugin" => {},
            "host" => {
              "planned" => true,
              "completed" => false,
              "privacy" => "original",
              "merge" => { "enabled" => false }
            }
          }
        })
  end

  def update_token(secret)
    api("PATCH", "/api/collections/plugin_instances/records/#{@state.fetch('instance_id')}",
        token: @state["user_token"], payload: { "auth" => { "token" => secret } })
  end

  def set_admin_connector(base_url, allow_private: nil)
    record = api("GET", "/api/collections/installed_plugins/records/#{@state.fetch('installed_id')}",
                 token: @state["super_token"])
    config = record["config"] || {}
    host = config["host"] ||= {}
    if base_url.nil?
      host.delete("connectors")
    else
      connector = { "baseURL" => base_url }
      connector["allowPrivate"] = allow_private unless allow_private.nil?
      host["connectors"] = { "allure" => connector }
    end
    api("PATCH", "/api/collections/installed_plugins/records/#{@state.fetch('installed_id')}",
        token: @state["super_token"], payload: { "config" => config })
  end

  def set_instance_connector(base_url, allow_private: nil)
    record = instance
    config = record["config"] || {}
    host = config["host"] ||= {}
    connector = { "baseURL" => base_url }
    connector["allowPrivate"] = allow_private unless allow_private.nil?
    host["connectors"] = { "allure" => connector }
    api("PATCH", "/api/collections/plugin_instances/records/#{@state.fetch('instance_id')}",
        token: @state["super_token"], payload: { "config" => config })
  end

  def reset_address
    set_admin_connector(nil)
    record = instance
    config = record["config"] || {}
    (config["host"] || {}).delete("connectors")
    api("PATCH", "/api/collections/plugin_instances/records/#{@state.fetch('instance_id')}",
        token: @state["super_token"], payload: { "config" => config })
    host = instance.dig("config", "host") || {}
    assert(!host.key?("connectors"), "test could not clear the instance connector override")
  end

  def print_sync(label, record)
    puts "#{label} #{JSON.generate({
      status: record['status'], last_sync_at: record['last_sync_at'],
      last_error: record['last_error'], retry_not_before: record['retry_not_before']
    })}"
  end

  def trigger_sync(label = "SYNC")
    before = instance
    api("POST", "/api/crons/plugin-sync", token: @state["super_token"], expected: [200, 202, 204])
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + ENV.fetch("SYNC_TIMEOUT", "600").to_i
    loop do
      current = instance
      changed = %w[status last_sync_at last_error retry_not_before updated].any? do |field|
        current[field] != before[field]
      end
      if changed && current["status"] != "syncing"
        print_sync(label, current)
        return current
      end
      if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
        print_sync("SYNC TIMEOUT", current)
        raise "sync did not finish before the timeout"
      end
      sleep 1
    end
  end

  def assert_success(record)
    error = record["last_error"] || {}
    assert(record["status"] == "configured" && error.empty?,
           "expected a successful sync, got #{record['status']} #{error}")
  end

  def assert_failure(record, code, status: nil, includes: [])
    error = record["last_error"] || {}
    message = error["message"].to_s
    assert(error["code"] == code, "expected error code #{code}, got #{error}")
    assert(status.nil? || record["status"] == status,
           "expected status #{status}, got #{record['status']}")
    assert(!message.empty?, "failure had no useful error message")
    includes.each do |text|
      assert(message.downcase.include?(text.downcase), "error #{message.inspect} does not include #{text.inspect}")
    end
  end

  def assert_counts(expected = nil)
    expected ||= @state.fetch("routes").length
    trails = all_records("trails")
    refs = all_records("trail_external_reference")
    assert(trails.length == expected, "expected #{expected} trails, got #{trails.length}")
    assert(refs.length == expected, "expected #{expected} external references, got #{refs.length}")
    assert(refs.map { |ref| ref["external_id"] }.uniq.length == expected, "external references are not unique")
    [trails, refs]
  end

  def verify_routes(gpx: true)
    trails, refs = assert_counts
    trails_by_id = trails.to_h { |trail| [trail["id"], trail] }
    refs_by_external_id = refs.to_h { |ref| [ref["external_id"], ref] }
    categories = all_records("categories").to_h { |category| [category["id"], category["name"]] }
    @state.fetch("routes").each do |route|
      ref = refs_by_external_id[route["id"]]
      assert(ref, "missing external reference for #{route['id']}")
      assert(ref["provider"] == "allure" && ref["plugin_id"] == "allure", "wrong external reference: #{ref}")
      trail = trails_by_id[ref["trail"]]
      assert(trail, "missing trail for #{route['id']}")
      assert(trail["name"] == route["name"], "wrong name for #{route['id']}: #{trail['name']}")
      assert(trail["description"].to_s == route["description"].to_s, "wrong description for #{route['id']}")
      assert(trail["public"] == false && trail["completed"] == false, "trail is not private and planned: #{route['id']}")
      assert((trail["distance"].to_f - route["distance"].to_f).abs < 0.001, "wrong distance for #{route['id']}")
      assert((trail["elevation_gain"].to_f - route["ascent"].to_f).abs < 0.001, "wrong ascent for #{route['id']}")
      assert((trail["elevation_loss"].to_f - route["descent"].to_f).abs < 0.001, "wrong descent for #{route['id']}")
      expected_category = { "cycling_road" => "Biking", "hiking" => "Hiking", "walking" => "Walking" }[route["sport"]].to_s
      assert(categories[trail["category"]].to_s == expected_category,
             "wrong category for #{route['id']}: #{categories[trail['category']].inspect}")
      verify_gpx(trail, route) if gpx
    end
    puts "VERIFIED #{trails.length} private trails, metrics, categories, external references#{gpx ? ' and stored GPX coordinates' : ''}"
  end

  def verify_gpx(trail, route)
    filename = trail["gpx"].to_s
    assert(!filename.empty?, "trail #{trail['id']} has no stored GPX")
    path = "/api/files/trails/#{escape(trail['id'])}/#{escape(filename)}"
    response = request("GET", WANDERER, path, token: @state["super_token"])
    assert(response.code == 200, "GPX download for #{route['id']} returned HTTP #{response.code}")
    actual = response.body.scan(/<trkpt\b[^>]*>/).map do |point|
      [point[/\blat="([^"]+)"/, 1].to_f, point[/\blon="([^"]+)"/, 1].to_f]
    end
    expected = route.fetch("coordinates").map { |lon, lat| [lat, lon] }
    assert(actual.length == expected.length, "wrong GPX point count for #{route['id']}")
    actual.zip(expected).each_with_index do |(a, e), index|
      assert((a[0] - e[0]).abs < 0.0000001 && (a[1] - e[1]).abs < 0.0000001,
             "wrong GPX coordinate #{index} for #{route['id']}: #{a} != #{e}")
    end
  end

  def escape(value)
    URI.encode_www_form_component(value.to_s).gsub("+", "%20")
  end

  def recover_with_read_token
    issue_token(%w[read])
    update_token(@state.fetch("token").fetch("secret"))
    record = trigger_sync("RECOVERY")
    assert_success(record)
    assert_counts
  end

  def main
    run_allure("setup")
    setup_wanderer
    set_admin_connector(GOOD_URL, allow_private: true)

    first = trigger_sync("FIRST SYNC")
    assert_success(first)
    verify_routes(gpx: true)
    assert(@state["routes"].length > 50, "first sync did not cross the batch size")
    assert(@state["routes"][2]["active"] == false, "inactive fixture was not created")

    before_ids = all_records("trails").map { |trail| trail["id"] }.sort
    second = trigger_sync("SECOND SYNC")
    assert_success(second)
    assert_counts
    assert(all_records("trails").map { |trail| trail["id"] }.sort == before_ids, "second sync changed trails")

    run_allure("add")
    third = trigger_sync("THIRD SYNC")
    assert_success(third)
    verify_routes(gpx: false)
    assert((all_records("trails").map { |trail| trail["id"] }.sort & before_ids) == before_ids,
           "third sync changed an existing trail")

    assert(@state.fetch("token").fetch("scopes") == %w[read], "plugin token is not read-only")
    denied = api("POST", "/api/rest/v1/routes", token: @state.fetch("token").fetch("secret"),
                 payload: {}, expected: [403], base: ALLURE)
    assert(denied["code"] == "insufficient_scope", "read-only token unexpectedly gained write access")
    puts "VERIFIED read-only token and one-route incremental sync"

    verify_sent_route_not_reimported
    verify_send_refused_on_released_host

    update_token("allure_pat_#{'x' * 43}")
    wrong = trigger_sync("WRONG TOKEN")
    assert_failure(wrong, "unauthorized", status: "needs_reauth", includes: ["token"])
    recover_with_read_token

    run_allure("revoke")
    revoked = trigger_sync("REVOKED TOKEN")
    assert_failure(revoked, "unauthorized", status: "needs_reauth", includes: ["token"])
    recover_with_read_token

    issue_token(%w[write])
    update_token(@state.fetch("token").fetch("secret"))
    no_read = trigger_sync("TOKEN WITHOUT READ")
    assert_failure(no_read, "unauthorized", status: "needs_reauth", includes: ["scope"])
    recover_with_read_token

    reset_address
    missing = trigger_sync("ADDRESS NOT SET")
    assert_failure(missing, "provider_unavailable", includes: ['connector "allure" is not configured'])
    set_admin_connector(GOOD_URL, allow_private: true)
    recovered = trigger_sync("RECOVERY ADDRESS SET")
    assert_success(recovered)
    assert_counts

    reset_address
    set_admin_connector(GOOD_URL) # No allowPrivate: the host default must be false.
    private_denied = trigger_sync("PRIVATE ADDRESS WITHOUT ALLOWPRIVATE")
    assert_failure(private_denied, "provider_unavailable", includes: ["outside allowed IP policy"])
    set_admin_connector(GOOD_URL, allow_private: true)
    set_instance_connector(GOOD_URL, allow_private: true)
    recovered = trigger_sync("RECOVERY ALLOWPRIVATE")
    assert_success(recovered)
    assert_counts

    @state["phase"] = "before-stop"
    write_state
    puts "DEFAULT PHASE BEFORE OUTAGE PASSED"
  end

  def stopped
    @state = read_state
    record = trigger_sync("ALLURE STOPPED")
    assert_failure(record, "provider_unavailable")
    @state["phase"] = "stopped"
    write_state
  end

  def after_stop
    @state = read_state
    recovered = trigger_sync("RECOVERY ALLURE RESTARTED")
    assert_success(recovered)
    assert_counts

    direct = request("GET", ALLURE, "/api/rest/v1/routes?limit=1",
                     token: @state.fetch("token").fetch("secret"), headers: { "Host" => "allure-rejected" })
    assert(direct.code == 403, "rejected Host did not return 403: #{direct.code}")
    problem = JSON.parse(direct.body) rescue nil
    assert(!problem.is_a?(Hash) || !problem.key?("code"), "host rejection unexpectedly had a problem document")
    puts "HOST REJECTION #{JSON.generate({ status: direct.code, problem_document: false })}"

    set_admin_connector(REJECTED_URL, allow_private: true)
    probe = trigger_sync("ADMIN ADDRESS CHANGE WITHOUT USER SAVE")
    if ENV["NEXT_WANDERER"] == "1"
      @state["admin_change_without_save"] = "administrator address applied immediately"
      puts "ADMIN_ADDRESS_CHANGE #{@state['admin_change_without_save']}"
      rejected = probe
      assert_failure(rejected, "provider_unavailable", status: "unavailable", includes: ["allowed hosts"])
    else
      assert_success(probe) # wanderer 0.21.2 keeps the instance's copied address.
      @state["admin_change_without_save"] = "existing instance kept its copied address"
      puts "ADMIN_ADDRESS_CHANGE #{@state['admin_change_without_save']}"
      set_instance_connector(REJECTED_URL, allow_private: true)
      rejected = trigger_sync("ALLURE REFUSES HOSTNAME")
      assert_failure(rejected, "provider_unavailable", status: "unavailable", includes: ["allowed hosts"])
    end

    set_admin_connector(GOOD_URL, allow_private: true)
    set_instance_connector(GOOD_URL, allow_private: true) unless ENV["NEXT_WANDERER"] == "1"
    recovered = trigger_sync("RECOVERY HOSTNAME")
    assert_success(recovered)
    assert_counts
    @state["phase"] = "done"
    write_state
    puts "ALL DEFAULT INTEGRATION SCENARIOS PASSED"
  end

  def rate
    run_allure("setup")
    setup_wanderer
    set_admin_connector(GOOD_URL, allow_private: true)
    first = trigger_sync("RATE FIRST SYNC")
    first_count = all_records("trails").length
    waited = 0
    retry_at = first["retry_not_before"].to_s
    if !retry_at.empty?
      delay = Time.parse(retry_at) - Time.now + 2
      if delay.positive?
        puts "Waiting #{delay.ceil}s for wanderer's rate-limit backoff"
        sleep delay
        waited = delay.ceil
      end
    elsif first["status"] == "rate_limited"
      sleep 65
      waited = 65
    end
    second = trigger_sync("RATE SECOND SYNC")
    final_count = all_records("trails").length
    result = {
      routes: @state.fetch("routes").length,
      first_status: first["status"], first_imported: first_count, first_error: first["last_error"],
      waited_seconds: waited,
      second_status: second["status"], final_imported: final_count, second_error: second["last_error"]
    }
    puts "RATE_RESULT #{JSON.generate(result)}"
    assert(second["status"] == "configured" && final_count == @state.fetch("routes").length,
           "the next sync did not finish the rate-limited import: #{result}")
    assert_counts
    @state["rate_result"] = result
    write_state
  end
end

require_relative "send"

test = IntegrationTest.new
case ENV.fetch("IT_PHASE", "main")
when "main" then test.main
when "stopped" then test.stopped
when "after-stop" then test.after_stop
when "rate" then test.rate
when "send" then test.send_trails
else raise "unknown integration phase"
end
