require "test_helper"

class ApiTokenTest < ActiveSupport::TestCase
  setup do
    @user = users(:one)
  end

  test "generate_for! creates hashed token and authenticates raw token" do
    token, raw = ApiToken.generate_for!(user: @user, name: "Claude Desktop")

    assert raw.start_with?(ApiToken::TOKEN_PREFIX)
    assert_equal raw[0, 12], token.token_prefix
    assert_not_equal raw, token.token_digest
    assert_equal token, ApiToken.authenticate(raw)
  end

  test "authenticate rejects revoked, expired, malformed, or inactive-user tokens" do
    token, raw = ApiToken.generate_for!(user: @user, name: "Test Client")
    assert_equal token, ApiToken.authenticate(raw)

    token.revoke!
    assert_nil ApiToken.authenticate(raw)

    expired_token, expired_raw = ApiToken.generate_for!(
      user: @user,
      name: "Expired",
      expires_at: 1.minute.ago
    )
    assert expired_token.expired?
    assert_nil ApiToken.authenticate(expired_raw)

    _, active_raw = ApiToken.generate_for!(user: @user, name: "Inactive user check")
    @user.update!(active: false)
    assert_nil ApiToken.authenticate(active_raw)
    assert_nil ApiToken.authenticate("invalid_prefix_123")
    assert_nil ApiToken.authenticate("")
  end

  test "validates scopes subset and non-empty scopes" do
    assert_raises(ActiveRecord::RecordInvalid) do
      ApiToken.generate_for!(user: @user, name: "No scopes", scopes: [])
    end

    token = ApiToken.new(
      user: @user,
      name: "Invalid scope",
      token_digest: ApiToken.digest("rmb_test"),
      token_prefix: "rmb_test1234",
      scopes: "reimbursements:read admin:all"
    )
    assert_not token.valid?
    assert token.errors[:scopes].any?
  end

  test "enforces maximum active tokens per user and keeps legacy tokens revocable" do
    ApiToken::MAX_ACTIVE_TOKENS_PER_USER.times do |i|
      ApiToken.generate_for!(user: @user, name: "Token #{i}")
    end

    assert_raises(ActiveRecord::RecordInvalid) do
      ApiToken.generate_for!(user: @user, name: "Token oltre limite")
    end

    @user.api_tokens.active.first.revoke!
    extra, = ApiToken.generate_for!(user: @user, name: "Token dopo revoca")
    assert extra.active?

    # Legacy token containing reimbursements:submit remains authenticatable and revocable
    legacy_raw = "rmb_legacy_test_token_123456"
    legacy = ApiToken.new(
      user: @user,
      name: "Legacy",
      token_digest: ApiToken.digest(legacy_raw),
      token_prefix: legacy_raw[0, 12],
      scopes: "reimbursements:read reimbursements:write reimbursements:submit"
    )
    legacy.save!(validate: false)
    assert_equal legacy, ApiToken.authenticate(legacy_raw)
    legacy.revoke!
    assert legacy.reload.revoked?
  end
end
