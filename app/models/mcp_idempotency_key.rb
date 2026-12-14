require "digest"

class McpIdempotencyKey < ApplicationRecord
  class ConflictError < StandardError; end

  belongs_to :user

  validates :tool_name, presence: true
  validates :key, presence: true, length: { maximum: 255 }
  validates :response_payload, presence: true
  validates :expires_at, presence: true

  def self.fetch_or_store(user:, tool_name:, key:, request_params: nil, ttl: 24.hours)
    return yield if key.blank?

    normalized_key = key.to_s.strip
    return yield if normalized_key.blank?

    digest = compute_digest(request_params)

    where(user: user, tool_name: tool_name.to_s, key: normalized_key)
      .where("expires_at <= ?", Time.current)
      .delete_all

    if (existing = find_by(user: user, tool_name: tool_name.to_s, key: normalized_key))
      ensure_digest_matches!(existing, digest, normalized_key)
      return JSON.parse(existing.response_payload, symbolize_names: true).merge(idempotent_replay: true)
    end

    result = yield
    return result if result.is_a?(Hash) && result[:_skip_idempotency]

    begin
      create!(
        user: user,
        tool_name: tool_name.to_s,
        key: normalized_key,
        request_digest: digest,
        response_payload: result.to_json,
        expires_at: Time.current + ttl
      )
    rescue ActiveRecord::RecordNotUnique
      if (existing = find_by(user: user, tool_name: tool_name.to_s, key: normalized_key))
        ensure_digest_matches!(existing, digest, normalized_key)
        return JSON.parse(existing.response_payload, symbolize_names: true).merge(idempotent_replay: true)
      end
      raise
    end

    result
  end

  def self.purge_expired!
    where("expires_at < ?", Time.current).delete_all
  end

  def self.compute_digest(request_params)
    return nil if request_params.nil?

    Digest::SHA256.hexdigest(canonicalize(request_params).to_json)
  end

  def self.canonicalize(value)
    case value
    when Hash
      value.each_with_object({}) { |(k, v), acc| acc[k.to_s] = canonicalize(v) }.sort.to_h
    when Array
      value.map { |item| canonicalize(item) }
    else
      value
    end
  end

  def self.ensure_digest_matches!(existing, digest, key)
    return if existing.request_digest.blank? || digest.blank?
    return if ActiveSupport::SecurityUtils.secure_compare(existing.request_digest, digest)

    raise ConflictError, "Idempotency key '#{key}' was already used with different parameters"
  end
  private_class_method :canonicalize, :ensure_digest_matches!
end
