module RimborsiMcp
  module Tools
    class UpdateExpenseTool < BaseTool
      tool_name "update_expense"
      description "Updates an expense inside an editable reimbursement (excluding approved or denied expenses). Does not expose deprecated fund_id or project fields."
      input_schema(
        properties: {
          reimbursement_id: { type: "integer", description: "ID of the reimbursement." },
          expense_id: { type: "integer", description: "ID of the expense to update." },
          purpose: { type: "string", description: "Expense description / purpose." },
          date: { type: "string", description: "Expense date in YYYY-MM-DD format." },
          amount: { type: "number", minimum: 0.01, description: "Total amount in EUR (non-car expenses)." },
          requested_amount: { type: "number", minimum: 0.01, description: "Requested reimbursement amount in EUR." },
          attachment_signed_id: { type: "string", description: "New signed blob ID to replace the receipt/invoice." },
          bank_receipt_signed_id: { type: "string", description: "New signed blob ID to replace the bank receipt." },
          vehicle_id: { type: "integer", description: "Vehicle ID (car expenses)." },
          calculation_date: { type: "string", description: "ACI calculation date in YYYY-MM-DD format (car expenses)." },
          departure: { type: "string", description: "Departure city (car expenses)." },
          arrival: { type: "string", description: "Arrival city (car expenses)." },
          distance: { type: "integer", minimum: 1, description: "One-way distance in km (car expenses)." },
          return_trip: { type: "boolean", description: "Round trip flag (car expenses)." },
          quota_capitale: { type: "number", minimum: 0, description: "ACI capital share rate (car expenses)." },
          carburante: { type: "number", minimum: 0, description: "ACI fuel share rate (car expenses)." },
          pneumatici: { type: "number", minimum: 0, description: "ACI tires share rate (car expenses)." },
          manutenzione: { type: "number", minimum: 0, description: "ACI maintenance share rate (car expenses)." }
        },
        required: %w[reimbursement_id expense_id]
      )

      def self.call(reimbursement_id:, expense_id:, purpose: nil, date: nil, amount: nil, requested_amount: nil,
                    attachment_signed_id: nil, bank_receipt_signed_id: nil, vehicle_id: nil, calculation_date: nil,
                    departure: nil, arrival: nil, distance: nil, return_trip: nil, quota_capitale: nil,
                    carburante: nil, pneumatici: nil, manutenzione: nil, server_context:)
        handle_mcp_errors do
          require_scope!(server_context, "reimbursements:write")
          user = current_user(server_context)

          reimboursement = find_user_reimbursement!(user, reimbursement_id)
          ensure_reimbursement_editable!(reimboursement)

          expense = reimboursement.expenses.find(expense_id)
          if expense.status_approved? || expense.status_denied?
            raise McpToolError, "Expense ##{expense.id} cannot be edited in status '#{expense.status}'"
          end

          attrs = {}
          attrs[:purpose] = purpose unless purpose.nil?
          attrs[:date] = parse_date!(date, field_name: "date") unless date.nil?
          attrs[:amount] = amount unless amount.nil?
          attrs[:requested_amount] = requested_amount unless requested_amount.nil?
          attrs[:vehicle] = user.vehicles.find(vehicle_id) unless vehicle_id.nil?
          attrs[:calculation_date] = parse_date!(calculation_date, field_name: "calculation_date") unless calculation_date.nil?
          attrs[:departure] = departure unless departure.nil?
          attrs[:arrival] = arrival unless arrival.nil?
          attrs[:distance] = distance unless distance.nil?
          attrs[:return_trip] = return_trip unless return_trip.nil?
          attrs[:quota_capitale] = quota_capitale unless quota_capitale.nil?
          attrs[:carburante] = carburante unless carburante.nil?
          attrs[:pneumatici] = pneumatici unless pneumatici.nil?
          attrs[:manutenzione] = manutenzione unless manutenzione.nil?

          attachment_blob = attachment_signed_id.present? ? resolve_unattached_blob!(attachment_signed_id, label: "attachment") : nil
          bank_receipt_blob = bank_receipt_signed_id.present? ? resolve_unattached_blob!(bank_receipt_signed_id, label: "bank_receipt") : nil

          expense.assign_attributes(attrs)
          expense.attachment.attach(attachment_blob) if attachment_blob
          expense.bank_receipt_attachment.attach(bank_receipt_blob) if bank_receipt_blob

          if expense.save
            json_response(expense: serialize_expense(expense.reload))
          else
            error_response(
              "Unable to update expense",
              errors: expense.errors.map { |err| { field: err.attribute.to_s, message: err.full_message } }
            )
          end
        end
      end
    end
  end
end
