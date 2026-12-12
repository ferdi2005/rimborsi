class McpIdempotencyKey < ApplicationRecord
  belongs_to :user

  validates :tool_name, presence: true
  validates :key, presence: true, length: { maximum: 255 }
  validates :response_payload, presence: true
  validates :expires_at, presence: true

  def self.fetch_or_store(user:, tool_name:, key:, ttl: 24.hours)
    return yield if key.blank?

    normalized_key = key.to_s.strip
    return yield if normalized_key.blank?

    where(user: user, tool_name: tool_name.to_s, key: normalized_key)
      .where("expires_at <= ?", Time.current)
      .delete_all

    if (existing = find_by(user: user, tool_name: tool_name.to_s, key: normalized_key))
      return JSON.parse(existing.response_payload, symbolize_names: true).merge(idempotent_replay: true)
    end

    result = yield
    return result if result.is_a?(Hash) && result[:_skip_idempotency]

    begin
      create!(
        user: user,
        tool_name: tool_name.to_s,
        key: normalized_key,
        response_payload: result.to_json,
        expires_at: Time.current + ttl
      )
    rescue ActiveRecord::RecordNotUnique
      if (existing = find_by(user: user, tool_name: tool_name.to_s, key: normalized_key))
        return JSON.parse(existing.response_payload, symbolize_names: true).merge(idempotent_replay: true)
      end
      raise
    end

    result
  end

  def self.purge_expired!
    where("expires_at < ?", Time.current).delete_all
  end
end
