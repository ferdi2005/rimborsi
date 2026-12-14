# frozen_string_literal: true

require Rails.root.join("lib/sentry_scrubber")

Sentry.init do |config|
  config.breadcrumbs_logger = [ :active_support_logger, :http_logger ]
  config.dsn = ENV["SENTRY_DSN"]
  config.traces_sample_rate = 1.0
  config.send_default_pii = true
  config.before_send = ->(event, hint) { SentryScrubber.call(event, hint) }
  config.before_send_transaction = ->(event, hint) { SentryScrubber.call(event, hint) }
end
