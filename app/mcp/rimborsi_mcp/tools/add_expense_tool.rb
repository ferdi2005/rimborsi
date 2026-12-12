module RimborsiMcp
  module Tools
    class AddExpenseTool < BaseTool
      tool_name "add_expense"
      description "Adds a standard (non-car) expense to an editable reimbursement, attaching already-uploaded blobs via signed IDs. Fund and project are inherited automatically from the reimbursement."
      input_schema(
        properties: {
          reimbursement_id: { type: "integer", description: "ID of the editable reimbursement." },
          purpose: { type: "string", description: "Expense description / purpose." },
          date: { type: "string", description: "Expense date in YYYY-MM-DD format." },
          amount: { type: "number", minimum: 0.01, description: "Total document/receipt amount in EUR." },
          requested_amount: { type: "number", minimum: 0.01, description: "Requested reimbursement amount in EUR (defaults to amount; cannot exceed amount)." },
          attachment_signed_id: { type: "string", description: "Signed blob ID of the receipt/invoice uploaded via create_upload_url." },
          bank_receipt_signed_id: { type: "string", description: "Signed blob ID of the bank receipt (required when reimbursement role is 'employee_collaborator')." },
          idempotency_key: { type: "string", maxLength: 255, description: "Optional idempotency key to prevent duplicate expenses on retries." }
        },
        required: %w[reimbursement_id purpose date amount attachment_signed_id]
      )

      def self.call(reimbursement_id:, purpose:, date:, amount:, attachment_signed_id:, requested_amount: nil, bank_receipt_signed_id: nil, idempotency_key: nil, server_context:)
        handle_mcp_errors do
          require_scope!(server_context, "reimbursements:write")
          user = current_user(server_context)

          reimboursement = find_user_reimbursement!(user, reimbursement_id)
          ensure_reimbursement_editable!(reimboursement)
          parsed_date = parse_date!(date, field_name: "date")

          with_idempotency(user, idempotency_key) do
            attachment_blob = resolve_unattached_blob!(attachment_signed_id, label: "attachment")
            bank_receipt_blob =
              if bank_receipt_signed_id.present?
                resolve_unattached_blob!(bank_receipt_signed_id, label: "bank_receipt")
              end

            expense = reimboursement.expenses.build(
              car: false,
              purpose: purpose,
              date: parsed_date,
              amount: amount,
              requested_amount: requested_amount || amount
            )
            expense.attachment.attach(attachment_blob)
            expense.bank_receipt_attachment.attach(bank_receipt_blob) if bank_receipt_blob

            saved, warnings = capture_new_notes(reimboursement) { expense.save }
            if saved
              {
                expense: serialize_expense(expense.reload),
                warnings: warnings
              }
            else
              {
                _skip_idempotency: true,
                error: "Unable to add expense",
                errors: expense.errors.map { |err| { field: err.attribute.to_s, message: err.full_message } }
              }
            end
          end
        end
      end
    end
  end
end
