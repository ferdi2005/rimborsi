module RimborsiMcp
  module Tools
    class ListReimbursementsTool < BaseTool
      tool_name "list_reimbursements"
      description "Lists recent reimbursements belonging to the authenticated user, optionally filtered by status."
      input_schema(
        properties: {
          statuses: {
            type: "array",
            items: { type: "string", enum: Reimboursement.statuses.keys },
            description: "Optional list of statuses to filter by (e.g. ['draft', 'created'])."
          },
          limit: {
            type: "integer",
            minimum: 1,
            maximum: 50,
            description: "Maximum number of reimbursements to return (default 20, max 50)."
          }
        },
        required: []
      )

      def self.call(statuses: nil, limit: 20, server_context:)
        handle_mcp_errors do
          require_scope!(server_context, "reimbursements:read")
          user = current_user(server_context)

          scope = user.reimboursements.includes(:fund, :bank_account, :expenses).order(created_at: :desc)
          if statuses.present?
            valid_statuses = Array(statuses).map(&:to_s) & Reimboursement.statuses.keys
            scope = scope.where(status: valid_statuses)
          end

          safe_limit = [ [ limit.to_i, 1 ].max, 50 ].min
          reimbursements = scope.limit(safe_limit).map do |r|
            serialize_reimbursement(r, server_context, include_expenses: false)
          end

          json_response(reimbursements: reimbursements)
        end
      end
    end
  end
end
