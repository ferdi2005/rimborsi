# frozen_string_literal: true

module SentryScrubber
  TOKEN_REGEX = /\brmb_[0-9a-f]{16,}\b/i
  SENSITIVE_HEADER_REGEX = /\A(authorization|cookie|set-cookie|x-api-key)\z/i
  SENSITIVE_ENV_REGEX = /\A(HTTP_(AUTHORIZATION|COOKIE|X_API_KEY)|rimborsi\.api_token)\z/i
  FILTERED = "[FILTERED]".freeze

  module_function

  def call(event, _hint = nil)
    return event if event.nil?

    scrub_request(event.request) if event.respond_to?(:request) && event.request
    scrub_breadcrumbs(event.breadcrumbs) if event.respond_to?(:breadcrumbs) && event.breadcrumbs
    scrub_message(event)
    event
  end

  def scrub_request(req)
    if req.respond_to?(:headers) && req.headers.is_a?(Hash)
      req.headers.each do |key, value|
        if key.to_s.match?(SENSITIVE_HEADER_REGEX)
          req.headers[key] = FILTERED
        elsif value.is_a?(String)
          req.headers[key] = scrub_tokens(value)
        end
      end
    end

    req.cookies = nil if req.respond_to?(:cookies=) && req.cookies.present?

    if req.respond_to?(:env) && req.env.is_a?(Hash)
      req.env.delete_if { |key, _| key.to_s.match?(SENSITIVE_ENV_REGEX) }
    end

    if req.respond_to?(:data) && req.respond_to?(:data=) && !req.data.nil?
      req.data = scrub_value(req.data)
    end
  end

  def scrub_breadcrumbs(breadcrumbs)
    return unless breadcrumbs.respond_to?(:buffer) && breadcrumbs.buffer.is_a?(Array)

    breadcrumbs.buffer.each do |crumb|
      next if crumb.nil?

      if crumb.respond_to?(:message) && crumb.respond_to?(:message=) && crumb.message.is_a?(String)
        crumb.message = scrub_tokens(crumb.message)
      end

      if crumb.respond_to?(:data) && crumb.respond_to?(:data=) && !crumb.data.nil?
        crumb.data = scrub_value(crumb.data, mask_sensitive_keys: true)
      end
    end
  end

  def scrub_message(event)
    return unless event.respond_to?(:message) && event.respond_to?(:message=)
    return unless event.message.is_a?(String)

    event.message = scrub_tokens(event.message)
  end

  def scrub_value(value, mask_sensitive_keys: false)
    case value
    when String
      scrub_tokens(value)
    when Hash
      value.each_with_object({}) do |(k, v), result|
        result[k] =
          if mask_sensitive_keys && k.to_s.match?(SENSITIVE_HEADER_REGEX)
            FILTERED
          else
            scrub_value(v, mask_sensitive_keys: mask_sensitive_keys)
          end
      end
    when Array
      value.map { |item| scrub_value(item, mask_sensitive_keys: mask_sensitive_keys) }
    else
      value
    end
  end

  def scrub_tokens(str)
    str.gsub(TOKEN_REGEX, FILTERED)
  end
end
