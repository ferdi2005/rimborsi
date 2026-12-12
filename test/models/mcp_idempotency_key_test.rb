require "test_helper"

class McpIdempotencyKeyTest < ActiveSupport::TestCase
  setup do
    @user = users(:one)
  end

  test "fetch_or_store caches successful result and replays without re-running block" do
    calls = 0
    first = McpIdempotencyKey.fetch_or_store(user: @user, tool_name: "create_reimbursement_draft", key: "req-1") do
      calls += 1
      { reimbursement: { id: 123 } }
    end

    second = McpIdempotencyKey.fetch_or_store(user: @user, tool_name: "create_reimbursement_draft", key: "req-1") do
      calls += 1
      { reimbursement: { id: 999 } }
    end

    assert_equal 1, calls
    assert_equal 123, first[:reimbursement][:id]
    assert_equal 123, second[:reimbursement][:id]
    assert_equal true, second[:idempotent_replay]
  end

  test "fetch_or_store skips persistence when _skip_idempotency is true" do
    calls = 0
    McpIdempotencyKey.fetch_or_store(user: @user, tool_name: "add_expense", key: "req-err") do
      calls += 1
      { _skip_idempotency: true, error: "validation error" }
    end

    McpIdempotencyKey.fetch_or_store(user: @user, tool_name: "add_expense", key: "req-err") do
      calls += 1
      { expense: { id: 55 } }
    end

    assert_equal 2, calls
  end

  test "purge_expired! deletes only expired keys" do
    McpIdempotencyKey.create!(
      user: @user,
      tool_name: "add_expense",
      key: "old-key",
      response_payload: "{}",
      expires_at: 1.hour.ago
    )
    active = McpIdempotencyKey.create!(
      user: @user,
      tool_name: "add_expense",
      key: "fresh-key",
      response_payload: "{}",
      expires_at: 1.hour.from_now
    )

    McpIdempotencyKey.purge_expired!
    assert_equal [ active.id ], McpIdempotencyKey.pluck(:id)
  end
end
