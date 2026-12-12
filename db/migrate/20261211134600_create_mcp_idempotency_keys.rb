class CreateMcpIdempotencyKeys < ActiveRecord::Migration[7.2]
  def change
    create_table :mcp_idempotency_keys do |t|
      t.references :user, null: false, foreign_key: true
      t.string :tool_name, null: false
      t.string :key, null: false
      t.text :response_payload, null: false
      t.datetime :expires_at, null: false

      t.timestamps
    end

    add_index :mcp_idempotency_keys, [ :user_id, :tool_name, :key ], unique: true, name: "idx_mcp_idempotency_unique"
    add_index :mcp_idempotency_keys, :expires_at
  end
end
