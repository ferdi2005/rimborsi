class UpdateMcpTablesForHardening < ActiveRecord::Migration[7.2]
  def change
    add_column :mcp_idempotency_keys, :request_digest, :string
    change_column_default :api_tokens,
                          :scopes,
                          from: "reimbursements:read reimbursements:write reimbursements:submit",
                          to: "reimbursements:read reimbursements:write"
  end
end
