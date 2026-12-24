# frozen_string_literal: true

require "cgi"
require "securerandom"

class IntegrationTest
  def allure_routes
    response = request("GET", ALLURE, "/api/rest/v1/routes?limit=100",
                       token: @state.fetch("token").fetch("secret"))
    assert(response.code == 200, "Allure route list returned HTTP #{response.code}: #{response.body[0, 500]}")
    page = JSON.parse(response.body)
    assert(page["next_cursor"].nil?, "route helper needs pagination")
    page.fetch("data")
  end

  def send_trail(trail_id)
    response = request("POST", WANDERER, "/plugins/trail-send",
                       token: @state["user_token"],
                       payload: { "pluginId" => "allure", "trailId" => trail_id })
    puts "SEND #{trail_id} HTTP #{response.code} #{response.body}"
    response
  end

  def assert_send_ok(response)
    assert(response.code == 200, "send returned HTTP #{response.code}: #{response.body[0, 800]}")
    assert(JSON.parse(response.body)["ok"] == true, "send did not return ok: #{response.body}")
  end

  def route_facts(route_id)
    run_allure("route-facts", route_id:)
    @state.fetch("route_facts").fetch(route_id)
  end

  def assert_coordinates(actual, expected)
    assert(actual.length == expected.length, "coordinate count #{actual.length} != #{expected.length}")
    actual.zip(expected).each_with_index do |(a, e), index|
      assert((a[0] - e[0]).abs < 0.0000001 && (a[1] - e[1]).abs < 0.0000001,
             "coordinate #{index}: #{a} != #{e}")
    end
  end

  def assert_allure_route(trail, coordinates: nil)
    key = "wanderer:#{trail.fetch('id')}"
    matches = allure_routes.select { |route| route["import_key"] == key }
    assert(matches.length == 1, "expected one Allure route for #{key}, got #{matches.length}")
    route = matches.first
    facts = route_facts(route.fetch("id"))
    assert(facts["visibility"] == "private", "route is not private: #{facts}")
    assert(facts["name"] == trail.fetch("name"), "route name #{facts['name']} != #{trail['name']}")
    assert(facts["import_key"] == key, "route key #{facts['import_key']} != #{key}")
    assert_coordinates(facts.fetch("coordinates"), coordinates || trail.fetch("send_coordinates"))
    route
  end

  def default_send_parts(index)
    longitude = -170.0 + index * 0.01
    latitude = -55.0 - index * 0.01
    [[[longitude, latitude], [longitude + 0.0001, latitude + 0.0001], [longitude + 0.0002, latitude]]]
  end

  def gpx_document(name, parts)
    segments = parts.map do |part|
      points = part.map do |longitude, latitude|
        format('<trkpt lon="%.6f" lat="%.6f"/>', longitude, latitude)
      end.join
      "<trkseg>#{points}</trkseg>"
    end.join
    <<~GPX
      <?xml version="1.0" encoding="UTF-8"?>
      <gpx version="1.1" creator="integration-send" xmlns="http://www.topografix.com/GPX/1/1">
        <trk>
          #{name && "<name>#{CGI.escapeHTML(name)}</name>"}
          #{segments}
        </trk>
      </gpx>
    GPX
  end

  def multipart_trail(method, path, fields, gpx, filename)
    boundary = "----AllureIntegration#{SecureRandom.hex(12)}"
    body = +""
    fields.each do |name, value|
      body << "--#{boundary}\r\nContent-Disposition: form-data; name=\"#{name}\"\r\n\r\n#{value}\r\n"
    end
    body << "--#{boundary}\r\nContent-Disposition: form-data; name=\"gpx\"; filename=\"#{filename}\"\r\n"
    body << "Content-Type: application/gpx+xml\r\n\r\n#{gpx}\r\n--#{boundary}--\r\n"
    request(method, WANDERER, path, token: @state["user_token"],
            headers: { "Content-Type" => "multipart/form-data; boundary=#{boundary}" }, body:)
  end

  def direct_allure_send(trail)
    query = URI.encode_www_form(
      "import_key" => "wanderer:#{trail.fetch('id')}",
      "name" => trail.fetch("name")
    )
    boundary = "----AllureDirect#{SecureRandom.hex(12)}"
    body = "--#{boundary}\r\nContent-Disposition: form-data; name=\"file\"; filename=\"trail.gpx\"\r\n"
    body << "Content-Type: application/gpx+xml\r\n\r\n#{trail.fetch('send_gpx')}\r\n--#{boundary}--\r\n"
    response = request("POST", ALLURE, "/api/rest/v1/routes?#{query}",
                       token: @state.fetch("token").fetch("secret"),
                       headers: { "Content-Type" => "multipart/form-data; boundary=#{boundary}" }, body:)
    puts "DIRECT ALLURE #{trail.fetch('id')} HTTP #{response.code} #{response.body}"
    response
  end

  def assert_direct_error(response, status, code)
    assert(response.code == status, "direct Allure status #{response.code}, want #{status}: #{response.body}")
    problem = JSON.parse(response.body)
    if code == "insufficient_scope"
      assert(problem["code"] == code, "direct Allure problem was not #{code}: #{response.body}")
    else
      assert(problem.fetch("errors", []).any? { |error| error["code"] == code },
             "direct Allure errors did not include #{code}: #{response.body}")
    end
  end

  def create_member_trail(key, name, index, parts: nil, gpx_name: nil)
    parts ||= default_send_parts(index)
    actor = all_records("activitypub_actors").find { |record| record["user"] == @state["user_id"] }
    assert(actor, "member actor was not created")
    gpx = gpx_document(gpx_name, parts)
    response = multipart_trail("POST", "/api/collections/trails/records", {
      "name" => name, "author" => actor.fetch("id"), "public" => "false", "completed" => "false"
    }, gpx, "#{key}.gpx")
    assert(response.code == 200, "create trail #{key} returned HTTP #{response.code}: #{response.body[0, 800]}")
    trail = JSON.parse(response.body)
    trail["send_coordinates"] = parts.flatten(1)
    trail["send_gpx"] = gpx
    @state["sent_trails"] ||= {}
    @state["sent_trails"][key] = trail
    write_state
    trail
  end

  def update_member_trail(key, trail, parts)
    gpx = gpx_document(nil, parts)
    response = multipart_trail("PATCH", "/api/collections/trails/records/#{trail.fetch('id')}",
                               {}, gpx, "changed.gpx")
    assert(response.code == 200, "update trail #{key} returned HTTP #{response.code}: #{response.body[0, 800]}")
    updated = JSON.parse(response.body)
    updated["send_coordinates"] = parts.flatten(1)
    updated["send_gpx"] = gpx
    @state["sent_trails"][key] = updated
    write_state
    updated
  end

  def verify_sent_route_not_reimported
    before_trails = all_records("trails").length
    before_refs = all_records("trail_external_reference").length
    run_allure("add-excluded")
    record = trigger_sync("WANDERER KEY NOT REIMPORTED")
    assert_success(record)
    assert(all_records("trails").length == before_trails, "sent route was imported back")
    assert(all_records("trail_external_reference").length == before_refs, "sent route gained a reference")
    puts "VERIFIED wanderer-prefixed route was not imported"
  end

  def verify_send_refused_on_released_host
    if ENV["NEXT_WANDERER"] == "1"
      puts "SKIP released-host send refusal: wanderer image is overridden"
      return
    end

    issue_token(%w[read write])
    update_token(@state.fetch("token").fetch("secret"))
    trail = all_records("trails").first
    before = allure_routes.length
    response = send_trail(trail.fetch("id"))
    after = allure_routes.length
    assert(response.code >= 400, "wanderer 0.21.2 accepted a send: #{response.code}")
    assert(after == before, "wanderer 0.21.2 created an Allure route")
    puts "VERIFIED wanderer 0.21.2 refuses sending without creating a route"
  end

  def send_trails
    ENV["ROUTE_COUNT"] = "0"
    @pending_scopes = "read,import"
    begin
      run_allure("setup")
    ensure
      @pending_scopes = nil
    end
    setup_wanderer
    set_admin_connector(GOOD_URL, allow_private: true)
    assert(@state.fetch("token").fetch("scopes").sort == %w[import read], "send token scopes are wrong")

    named = create_member_trail("named", "Member named trail", 0, gpx_name: "Different GPX name")
    unnamed = create_member_trail("unnamed", "Member unnamed trail", 1)
    assert_send_ok(send_trail(named.fetch("id")))
    assert_send_ok(send_trail(unnamed.fetch("id")))
    assert(allure_routes.length == 2, "first sends did not create exactly two routes")
    named_route = assert_allure_route(named)
    unnamed_route = assert_allure_route(unnamed)
    puts "SCENARIO 1 named and unnamed GPX trails became private routes with matching names, keys and coordinates"

    assert_send_ok(send_trail(named.fetch("id")))
    assert_send_ok(send_trail(unnamed.fetch("id")))
    assert(allure_routes.length == 2, "replay created a duplicate")
    assert(allure_routes.find { |route| route["import_key"] == "wanderer:#{named['id']}" }["id"] == named_route["id"],
           "named replay changed route identity")
    assert(allure_routes.find { |route| route["import_key"] == "wanderer:#{unnamed['id']}" }["id"] == unnamed_route["id"],
           "unnamed replay changed route identity")
    puts "SCENARIO 2 replay created nothing"

    before_trails = all_records("trails").length
    before_refs = all_records("trail_external_reference").length
    record = trigger_sync("SYNC AFTER SEND")
    assert_success(record)
    assert(all_records("trails").length == before_trails, "sync copied a sent trail back")
    assert(all_records("trail_external_reference").length == before_refs, "sync created an external reference")
    assert(allure_routes.length == 2, "sync changed Allure routes")
    puts "SCENARIO 3 next sync copied nothing back and had no error status"

    original = route_facts(named_route.fetch("id"))
    named = update_member_trail("named", named, default_send_parts(10))
    before_ids = allure_routes.map { |route| route["id"] }.sort
    refused = send_trail(named.fetch("id"))
    assert(refused.code >= 400, "edited trail was accepted: #{refused.code}")
    assert(refused.body.include?("Provider request failed: 422."), "edited host error did not report 422: #{refused.body}")
    direct = direct_allure_send(named)
    assert_direct_error(direct, 422, "geometry_changed")
    assert(allure_routes.map { |route| route["id"] }.sort == before_ids, "edited send changed Allure")
    assert_coordinates(route_facts(named_route.fetch("id")).fetch("coordinates"), original.fetch("coordinates"))
    puts "SCENARIO 4 edited track was refused and Allure stayed unchanged: #{refused.body}"

    run_allure("delete-route", route_id: named_route.fetch("id"))
    assert(allure_routes.length == 1, "route deletion did not happen")
    assert_send_ok(send_trail(named.fetch("id")))
    assert(allure_routes.length == 2, "sending after deletion did not recreate one route")
    assert_allure_route(named)
    puts "SCENARIO 4 sending worked after deleting the Allure route"

    touching_parts = [
      [[-160.0, -50.0], [-160.0, -50.0001]],
      [[-160.0, -50.00015], [-160.0, -50.0002]]
    ]
    touching = create_member_trail("touching", "Touching parts", 2, parts: touching_parts)
    assert_send_ok(send_trail(touching.fetch("id")))
    assert(allure_routes.length == 3, "touching parts were not accepted")
    assert_allure_route(touching)

    gap_parts = [
      [[-161.0, -50.0], [-161.0, -50.0001]],
      [[-161.0, -50.002], [-161.0, -50.0021]]
    ]
    gap = create_member_trail("gap", "Real gap", 3, parts: gap_parts)
    before = allure_routes.length
    refused = send_trail(gap.fetch("id"))
    assert(refused.code >= 400, "real gap was accepted: #{refused.code}")
    assert(refused.body.include?("Provider request failed: 422."), "gap host error did not report 422: #{refused.body}")
    direct = direct_allure_send(gap)
    assert_direct_error(direct, 422, "multiple_parts")
    assert(allure_routes.length == before, "real gap created a route")
    puts "SCENARIO 5 touching parts accepted; real gap refused: #{refused.body}"

    issue_token(%w[read])
    update_token(@state.fetch("token").fetch("secret"))
    limited = create_member_trail("read-only", "Read only token", 4)
    before = allure_routes.length
    refused = send_trail(limited.fetch("id"))
    assert(refused.code >= 400, "read-only token sent a trail: #{refused.code}")
    assert(refused.body.include?("Provider request failed: 403."), "read-only host error did not report 403: #{refused.body}")
    direct = direct_allure_send(limited)
    assert_direct_error(direct, 403, "insufficient_scope")
    assert(direct.body.include?("import or write"), "direct Allure error did not name missing permission: #{direct.body}")
    assert(allure_routes.length == before, "read-only token created a route")
    puts "SCENARIO 6 read-only token could not send and created nothing: #{refused.body}"

    @state["phase"] = "send-done"
    write_state
    puts "ALL SEND INTEGRATION SCENARIOS PASSED"
  end
end
