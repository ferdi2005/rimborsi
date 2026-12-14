require "digest"
require "securerandom"

class ApiToken < ApplicationRecord
  TOKEN_PREFIX = "rmb_".freeze
  ALL_SCOPES = %w[reimbursements:read reimbursements:write].freeze
  MAX_ACTIVE_TOKENS_PER_USER = 10

  belongs_to :user

  validates :name, presence: true, length: { minimum: 2, maximum: 100 }
  validates :token_digest, presence: true, uniqueness: true
  validates :token_prefix, presence: true
  validate :validate_scopes_subset, if: -> { new_record? || will_save_change_to_scopes? }
  validate :validate_active_tokens_limit, on: :create

  scope :active, -> { where(revoked_at: nil).where("expires_at IS NULL OR expires_at > ?", Time.current) }

  def self.digest(raw_token)
    Digest::SHA256.hexdigest(raw_token.to_s)
  end

  def self.generate_for!(user:, name:, scopes: ALL_SCOPES, expires_at: nil)
    raw_token = "#{TOKEN_PREFIX}#{SecureRandom.hex(24)}"
    normalized_scopes = normalize_scopes(scopes)

    record = create!(
      user: user,
      name: name.to_s.strip,
      token_digest: digest(raw_token),
      token_prefix: raw_token[0, 12],
      scopes: normalized_scopes.join(" "),
      expires_at: expires_at
    )

    [ record, raw_token ]
  end

  def self.normalize_scopes(scopes)
    requested = Array(scopes).flat_map { |s| s.to_s.split(/\s+/) }.reject(&:blank?).uniq
    requested & ALL_SCOPES
  end

  def self.authenticate(raw_token)
    token_str = raw_token.to_s
    return nil if token_str.blank? || !token_str.start_with?(TOKEN_PREFIX)

    computed_digest = digest(token_str)
    token = find_by(token_digest: computed_digest)
    return nil unless token
    return nil unless ActiveSupport::SecurityUtils.secure_compare(token.token_digest, computed_digest)
    return nil unless token.active?
    return nil unless token.user&.active_for_authentication?

    token
  end

  def active?
    !revoked? && !expired?
  end

  def revoked?
    revoked_at.present?
  end

  def expired?
    expires_at.present? && expires_at <= Time.current
  end

  def revoke!
    update!(revoked_at: Time.current) unless revoked?
  end

  def touch_last_used!
    update_column(:last_used_at, Time.current)
  end

  def scope_list
    scopes.to_s.split(/\s+/).reject(&:blank?)
  end

  def allows?(scope)
    scope_list.include?(scope.to_s)
  end

  private

  def validate_scopes_subset
    list = scope_list
    if list.empty?
      errors.add(:scopes, :empty)
      return
    end

    invalid = list - ALL_SCOPES
    if invalid.any?
      errors.add(:scopes, :invalid_scopes, scopes: invalid.join(", "))
    end
  end

  def validate_active_tokens_limit
    return unless user
    return if user.api_tokens.active.count < MAX_ACTIVE_TOKENS_PER_USER

    errors.add(:base, :max_active_tokens, limit: MAX_ACTIVE_TOKENS_PER_USER)
  end
end
