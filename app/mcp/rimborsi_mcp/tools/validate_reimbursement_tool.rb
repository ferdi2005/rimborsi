module RimborsiMcp
  module Tools
    class ValidateReimbursementTool < BaseTool
      tool_name "validate_reimbursement"
      description "Simulates transitioning a draft reimbursement to 'created' without saving, returning validation errors, duplicate-attachment warnings, and a complete summary for user confirmation."
      input_schema(
        properties: {
          reimbursement_id: { type: "integer", description: "ID of the reimbursement to validate." }
        },
        required: [ "reimbursement_id" ]
      )

      def self.call(reimbursement_id:, server_context:)
        handle_mcp_errors do
          require_scope!(server_context, "reimbursements:read")
          user = current_user(server_context)

          reimboursement = user.reimboursements
                               .includes(:fund, :bank_account, :notes, expenses: [ :vehicle, { attachment_attachment: :blob, bank_receipt_attachment_attachment: :blob } ])
                               .find(reimbursement_id)

          original_status = reimboursement.status
          reimboursement.status = "created" if reimboursement.status_draft?

          is_valid = reimboursement.valid?
          errors = is_valid ? [] : collect_validation_errors(reimboursement)
          warnings = duplicate_warnings_for(reimboursement)

          reimboursement.status = original_status

          json_response(
            valid: is_valid,
            status: original_status,
            errors: errors,
            warnings: warnings,
            summary: {
              id: reimboursement.id,
              fund: reimboursement.fund&.name,
              project: reimboursement.project,
              role: reimboursement.display_role,
              bank_account_iban: reimboursement.bank_account&.iban,
              expenses_count: reimboursement.expenses.size,
              total_amount: reimboursement.total_amount.to_f.round(2),
              url: reimbursement_url(reimboursement, server_context)
            }
          )
        end
      end
    end
  end
end
