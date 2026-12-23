# frozen_string_literal: true

# Executed inside the Allure image with `bin/rails runner`. Secrets are passed
# to the test driver through its private, disposable Docker volume, never stdout.
require "json"
require "stringio"
require "cgi"

module IntegrationAllure
  STATE_PATH = "/work/state.json"
  PASSWORD = "integration-allure-password"

  module_function

  def read_state
    JSON.parse(File.read(STATE_PATH))
  end

  def write_state(state)
    File.write(STATE_PATH, JSON.pretty_generate(state))
    File.chmod(0o600, STATE_PATH)
  end

  def setup
    user = User.create!(
      username: "integration",
      email_address: "integration@example.test",
      password: PASSWORD,
      password_confirmation: PASSWORD
    )
    scopes = ENV.fetch("IT_SCOPES", "read").split(",")
    token, secret = ApiToken.issue!(user:, name: "integration-main", scopes:)
    write_state(
      "allure_user_id" => user.id,
      "token" => { "id" => token.id, "secret" => secret, "scopes" => token.scopes },
      "routes" => []
    )
    add(ENV.fetch("ROUTE_COUNT", "55").to_i)
  end

  def add(total = nil)
    state = read_state
    user = User.find(state.fetch("allure_user_id"))
    total ||= state.fetch("routes").length + 1
    state.fetch("routes").length.upto(total - 1) do |index|
      course = course_for(index)
      result = Segments::PlannedRouteImporter.new(
        user:, course:, import_key: "integration-#{index}"
      ).call
      raise "route #{index} was refused: #{result.segment.errors.full_messages.join(', ')}" unless result.success?

      segment = result.segment
      segment.update!(active: false) if index == 2
      segment.reload
      state.fetch("routes") << {
        "id" => segment.to_param,
        "name" => segment.name,
        "description" => segment.description,
        "sport" => segment.sport&.slug,
        "distance" => segment.distance.to_f,
        "ascent" => segment.ascent&.to_f,
        "descent" => segment.descent&.to_f,
        "active" => segment.active,
        "coordinates" => course.coordinates
      }
    end
    write_state(state)
    puts "Allure routes ready: #{state.fetch('routes').length}"
  end

  def course_for(index)
    latitude = -55.0 + (index % 100) * 0.01
    longitude = -170.0 + (index / 100) * 0.01
    coordinates = [
      [longitude, latitude],
      [longitude + 0.0001, latitude + 0.0001],
      [longitude + 0.0002, latitude]
    ]
    elevations = case index
                 when 0 then [100.0, 125.0, 110.0]
                 when 2 then [50.0, 60.0, 55.0]
                 end
    name = case index
           when 0 then "Integration col"
           when 1 then "Integration without sport"
           when 2 then "Integration inactive"
           else format("Integration route %03d", index)
           end
    description = case index
                  when 0 then "Synthetic col with elevation"
                  when 2 then "Inactive synthetic route"
                  end
    sport = case index
            when 0 then "cycling_road"
            when 1 then nil
            when 2 then "hiking"
            else "walking"
            end
    points = coordinates.each_with_index.map do |(lon, lat), point_index|
      elevation = elevations && format('<ele>%.2f</ele>', elevations[point_index])
      format('<trkpt lat="%.6f" lon="%.6f">%s</trkpt>', lat, lon, elevation)
    end.join
    gpx = <<~GPX
      <?xml version="1.0" encoding="UTF-8"?>
      <gpx version="1.1" creator="integration" xmlns="http://www.topografix.com/GPX/1/1">
        <trk>
          <name>#{CGI.escapeHTML(name)}</name>
          #{description && "<desc>#{CGI.escapeHTML(description)}</desc>"}
          <trkseg>#{points}</trkseg>
        </trk>
      </gpx>
    GPX
    parsed = Allure::Courses::FileReader.read(StringIO.new(gpx), filename: "integration.gpx")
    raise "synthetic GPX was refused: #{parsed.rejections.inspect}" unless parsed.rejections.empty?

    parsed.courses.first.with(name:, description:, sport_slug: sport)
  end

  def issue
    state = read_state
    user = User.find(state.fetch("allure_user_id"))
    scopes = ENV.fetch("IT_SCOPES", "read").split(",")
    token, secret = ApiToken.issue!(user:, name: "integration-#{SecureRandom.hex(4)}", scopes:)
    state["token"] = { "id" => token.id, "secret" => secret, "scopes" => token.scopes }
    write_state(state)
    puts "Allure token issued with scopes: #{token.scopes.join(',')}"
  end

  def revoke
    state = read_state
    ApiToken.find(state.fetch("token").fetch("id")).revoke!(by: "owner")
    puts "Allure token revoked"
  end

  def add_excluded
    state = read_state
    user = User.find(state.fetch("allure_user_id"))
    course = course_for(999)
    result = Segments::PlannedRouteImporter.new(
      user:, course:, import_key: "wanderer:previously-sent"
    ).call
    raise "excluded route was refused: #{result.segment.errors.full_messages.join(', ')}" unless result.success?

    state["excluded_routes"] ||= []
    state["excluded_routes"] << result.segment.to_param
    write_state(state)
    puts "Allure route with a wanderer key ready"
  end

  def delete_route
    segment = Segment.find_by_short_id!(ENV.fetch("IT_ROUTE_ID"))
    segment.destroy!
    puts "Allure route deleted"
  end

  def route_facts
    state = read_state
    segment = Segment.find_by_short_id!(ENV.fetch("IT_ROUTE_ID"))
    state["route_facts"] ||= {}
    state["route_facts"][segment.to_param] = {
      "name" => segment.name,
      "import_key" => segment.import_key,
      "visibility" => segment.visibility,
      "coordinates" => segment.geom.points.map { |point| [point.x, point.y] }
    }
    write_state(state)
    puts "Allure route facts recorded"
  end
end

case ENV.fetch("IT_ACTION")
when "setup" then IntegrationAllure.setup
when "add" then IntegrationAllure.add(ENV["IT_TOTAL"]&.to_i)
when "issue" then IntegrationAllure.issue
when "revoke" then IntegrationAllure.revoke
when "add-excluded" then IntegrationAllure.add_excluded
when "delete-route" then IntegrationAllure.delete_route
when "route-facts" then IntegrationAllure.route_facts
else raise "unknown Allure integration action"
end
