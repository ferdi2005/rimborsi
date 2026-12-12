module RimborsiMcp
  module Tools
    class ListActiveFundsTool < BaseTool
      tool_name "list_active_funds"
      description "Lists all active funds available when creating or updating a reimbursement."
      input_schema(
        properties: {},
        required: []
      )

      def self.call(server_context:)
        handle_mcp_errors do
          require_scope!(server_context, "reimbursements:read")
          current_user(server_context)

          funds = Fund.active.order(:name).map do |fund|
            {
              id: fund.id,
              name: fund.name
            }
          end

          json_response(funds: funds)
        end
      end
    end
  end
end
