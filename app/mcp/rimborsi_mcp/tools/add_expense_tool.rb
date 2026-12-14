module RimborsiMcp
  module Tools
    class AddExpenseTool < BaseTool
      tool_name "add_expense"
      description "Adds a standard (non-car) expense to an editable reimbursement, attaching already-uploaded blobs via signed IDs. Fund and project are inherited automatically from the reimbursement."
      input_schema(
        properties: {
          reimbursement_id: { type: "integer", description: "ID of the editable reimbursement." },
          purpose: { type: "string", maxLength: 2000, description: "Short, human-readable expense description (e.g. 'Biglietto treno Bari - Milano', 'Pernottamento hotel'). Do NOT include invoice/receipt numbers, document IDs, or filenames (they are already in the attached file)." },
          date: { type: "string", description: "Expense date in YYYY-MM-DD format." },
          amount: { type: "number", minimum: 0.01, maximum: MAX_DECIMAL_AMOUNT, description: "Total document/receipt amount in EUR." },
          requested_amount: { type: "number", minimum: 0.01, maximum: MAX_DECIMAL_AMOUNT, description: "Requested reimbursement amount in EUR (defaults to amount; cannot exceed amount)." },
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
          ensure_requested_amount_within_amount!(amount: amount, requested_amount: requested_amount || amount)

          req_params = {
            reimbursement_id: reimboursement.id,
            purpose: purpose,
            date: parsed_date.iso8601,
            amount: amount.to_f,
            requested_amount: (requested_amount || amount).to_f,
            attachment_signed_id: attachment_signed_id,
            bank_receipt_signed_id: bank_receipt_signed_id
          }

          with_idempotency(user, idempotency_key, request_params: req_params) do
            attachment_blob = resolve_unattached_blob!(attachment_signed_id, label: "attachment", user: user)
            bank_receipt_blob =
              if bank_receipt_signed_id.present?
                resolve_unattached_blob!(bank_receipt_signed_id, label: "bank_receipt", user: user)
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
