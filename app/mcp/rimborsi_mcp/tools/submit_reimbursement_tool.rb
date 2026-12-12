module RimborsiMcp
  module Tools
    class SubmitReimbursementTool < BaseTool
      tool_name "submit_reimbursement"
      description "Submits a draft reimbursement (transitions status from 'draft' to 'created'). Only call after running validate_reimbursement, presenting the full summary to the user, and receiving explicit user confirmation (confirmed: true)."
      input_schema(
        properties: {
          reimbursement_id: { type: "integer", description: "ID of the draft reimbursement to submit." },
          confirmed: { type: "boolean", description: "Must be true after explicit user confirmation." }
        },
        required: %w[reimbursement_id confirmed]
      )

      def self.call(reimbursement_id:, confirmed:, server_context:)
        handle_mcp_errors do
          require_scope!(server_context, "reimbursements:submit")
          user = current_user(server_context)

          unless confirmed == true
            raise McpToolError, "Explicit user confirmation is required (confirmed: true) before submitting a reimbursement"
          end

          reimboursement = find_user_reimbursement!(user, reimbursement_id)
          unless reimboursement.status_draft?
            raise McpToolError, "Reimbursement ##{reimboursement.id} is already in status '#{reimboursement.status}' and cannot be submitted from draft"
          end

          reimboursement.status = "created"
          if reimboursement.valid? && reimboursement.save
            json_response(reimbursement: serialize_reimbursement(reimboursement.reload, server_context, include_expenses: true))
          else
            errors = collect_validation_errors(reimboursement)
            reimboursement.status = "draft"
            error_response("Cannot submit reimbursement due to validation errors", errors: errors)
          end
        end
      end
    end
  end
end
