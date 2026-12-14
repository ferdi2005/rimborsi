require "test_helper"

class ApiTokensControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @user = users(:one)
    @other_user = users(:two)
  end

  test "requires authentication" do
    get api_tokens_url
    assert_redirected_to new_user_session_url
  end

  test "lists, creates, and revokes api tokens for current user" do
    sign_in @user

    get api_tokens_url
    assert_response :success

    assert_difference("@user.api_tokens.count", 1) do
      post api_tokens_url, params: {
        api_token: {
          name: "Laptop MCP",
          expires_in_days: "30",
          scopes: %w[reimbursements:read reimbursements:write]
        }
      }
    end
    assert_redirected_to api_tokens_url
    follow_redirect!
    assert_response :success
    assert_match(/no-store/, response.headers["Cache-Control"].to_s)
    assert_select "code#created-api-token"

    created = @user.api_tokens.order(:id).last
    assert_equal "Laptop MCP", created.name
    assert_equal %w[reimbursements:read reimbursements:write], created.scope_list
    assert created.expires_at.present?

    delete api_token_url(created)
    assert_redirected_to api_tokens_url
    assert created.reload.revoked?
  end

  test "cannot revoke another user's token" do
    other_token, = ApiToken.generate_for!(user: @other_user, name: "Other")
    sign_in @user

    delete api_token_url(other_token)
    assert_response :not_found
    assert other_token.reload.active?
  end
end
