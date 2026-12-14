# frozen_string_literal: true

require "test_helper"
require "stringio"
require Rails.root.join("lib/sentry_scrubber")

class SentryScrubberTest < ActiveSupport::TestCase
  SAMPLE_TOKEN = "rmb_0123456789abcdef0123456789abcdef0123456789abcdef".freeze

  setup do
    @config = Sentry::Configuration.new
    @config.send_default_pii = true
    @env = {
      "REQUEST_METHOD" => "POST",
      "PATH_INFO" => "/mcp",
      "HTTP_HOST" => "rimborsi.example.test",
      "HTTP_AUTHORIZATION" => "Bearer #{SAMPLE_TOKEN}",
      "HTTP_COOKIE" => "_rimborsi_session=secretcookie",
      "HTTP_X_API_KEY" => "another-secret",
      "HTTP_ACCEPT" => "application/json",
      "CONTENT_TYPE" => "application/json",
      "rack.input" => StringIO.new({ token: SAMPLE_TOKEN, nested: [ "keep", "bearer #{SAMPLE_TOKEN}" ] }.to_json)
    }
  end

  test "scrubs authorization headers, cookies, message, data, and breadcrumbs on ErrorEvent" do
    event = Sentry::ErrorEvent.new(
      configuration: @config,
      message: "Auth error for token #{SAMPLE_TOKEN}"
    )
    event.rack_env = @env

    buffer = Sentry::BreadcrumbBuffer.new(10)
    buffer.record(
      Sentry::Breadcrumb.new(
        message: "Calling MCP with #{SAMPLE_TOKEN}",
        data: {
          "authorization" => "Bearer #{SAMPLE_TOKEN}",
          "cookie" => "secret",
          "info" => "token=#{SAMPLE_TOKEN}",
          "safe" => "ok"
        }
      )
    )
    event.breadcrumbs = buffer

    scrubbed = SentryScrubber.call(event)

    assert_equal "[FILTERED]", scrubbed.request.headers["Authorization"]
    assert_equal "[FILTERED]", scrubbed.request.headers["X-Api-Key"]
    assert_equal "application/json", scrubbed.request.headers["Accept"]
    assert_equal "application/json", scrubbed.request.headers["Content-Type"]
    assert_nil scrubbed.request.cookies

    assert_not_includes scrubbed.request.data.to_s, SAMPLE_TOKEN
    assert_includes scrubbed.request.data.to_s, "[FILTERED]"
    assert_equal "Auth error for token [FILTERED]", scrubbed.message

    crumb = scrubbed.breadcrumbs.buffer.compact.first
    assert_equal "Calling MCP with [FILTERED]", crumb.message
    assert_equal "[FILTERED]", crumb.data["authorization"]
    assert_equal "[FILTERED]", crumb.data["cookie"]
    assert_equal "token=[FILTERED]", crumb.data["info"]
    assert_equal "ok", crumb.data["safe"]
  end

  test "scrubs authorization headers and cookies on TransactionEvent" do
    hub = Sentry::Hub.new(Sentry::Client.new(@config), Sentry::Scope.new)
    tx = Sentry::Transaction.new(op: "http.server", name: "McpController#handle", hub: hub)
    tx_event = Sentry::TransactionEvent.new(configuration: @config, transaction: tx)
    tx_event.rack_env = @env

    scrubbed = SentryScrubber.call(tx_event)

    assert_equal "[FILTERED]", scrubbed.request.headers["Authorization"]
    assert_equal "application/json", scrubbed.request.headers["Accept"]
    assert_nil scrubbed.request.cookies
  end
end
