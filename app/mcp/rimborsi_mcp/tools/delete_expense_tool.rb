module RimborsiMcp
  module Tools
    class DeleteExpenseTool < BaseTool
      tool_name "delete_expense"
      description "Deletes an expense from an editable reimbursement owned by the authenticated user."
      input_schema(
        properties: {
          reimbursement_id: { type: "integer", description: "ID of the reimbursement." },
          expense_id: { type: "integer", description: "ID of the expense to delete." }
        },
        required: %w[reimbursement_id expense_id]
      )

      def self.call(reimbursement_id:, expense_id:, server_context:)
        handle_mcp_errors do
          require_scope!(server_context, "reimbursements:write")
          user = current_user(server_context)

          reimboursement = find_user_reimbursement!(user, reimbursement_id)
          ensure_reimbursement_editable!(reimboursement)

          expense = reimboursement.expenses.find(expense_id)
          if expense.status_approved? || expense.status_denied?
            raise McpToolError, "Expense ##{expense.id} cannot be deleted in status '#{expense.status}'"
          end

          if !reimboursement.status_draft? && reimboursement.expenses.count <= 1
            raise McpToolError, "Cannot delete the last expense from a non-draft reimbursement"
          end

          expense.destroy!
          json_response(deleted: true, expense_id: expense_id, reimbursement_id: reimboursement.id)
        end
      end
    end
  end
end
