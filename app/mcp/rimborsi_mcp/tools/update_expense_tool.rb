module RimborsiMcp
  module Tools
    class UpdateExpenseTool < BaseTool
      tool_name "update_expense"
      description "Updates an expense inside an editable reimbursement (excluding approved or denied expenses). Does not expose deprecated fund_id or project fields."
      input_schema(
        properties: {
          reimbursement_id: { type: "integer", description: "ID of the reimbursement." },
          expense_id: { type: "integer", description: "ID of the expense to update." },
          purpose: { type: "string", maxLength: 2000, description: "Short, human-readable expense description (e.g. 'Biglietto treno Bari - Milano', 'Pernottamento hotel'). Do NOT include invoice/receipt numbers, document IDs, or filenames." },
          date: { type: "string", description: "Expense date in YYYY-MM-DD format." },
          amount: { type: "number", minimum: 0.01, maximum: MAX_DECIMAL_AMOUNT, description: "Total amount in EUR (non-car expenses)." },
          requested_amount: { type: "number", minimum: 0.01, maximum: MAX_DECIMAL_AMOUNT, description: "Requested reimbursement amount in EUR." },
          attachment_signed_id: { type: "string", description: "New signed blob ID to replace the receipt/invoice." },
          bank_receipt_signed_id: { type: "string", description: "New signed blob ID to replace the bank receipt." },
          vehicle_id: { type: "integer", description: "Vehicle ID (car expenses)." },
          calculation_date: { type: "string", description: "ACI calculation date in YYYY-MM-DD format (car expenses)." },
          departure: { type: "string", maxLength: 255, description: "Departure city (car expenses)." },
          arrival: { type: "string", maxLength: 255, description: "Arrival city (car expenses)." },
          distance: { type: "integer", minimum: 1, maximum: MAX_DISTANCE_KM, description: "One-way distance in km (car expenses)." },
          return_trip: { type: "boolean", description: "Round trip flag (car expenses)." },
          quota_capitale: { type: "number", minimum: 0, maximum: MAX_DECIMAL_RATE, description: "ACI capital share rate (car expenses)." },
          carburante: { type: "number", minimum: 0, maximum: MAX_DECIMAL_RATE, description: "ACI fuel share rate (car expenses)." },
          pneumatici: { type: "number", minimum: 0, maximum: MAX_DECIMAL_RATE, description: "ACI tires share rate (car expenses)." },
          manutenzione: { type: "number", minimum: 0, maximum: MAX_DECIMAL_RATE, description: "ACI maintenance share rate (car expenses)." }
        },
        required: %w[reimbursement_id expense_id]
      )

      CAR_ONLY_PARAMS = %i[
        vehicle_id calculation_date departure arrival distance return_trip
        quota_capitale carburante pneumatici manutenzione
      ].freeze

      NON_CAR_ONLY_PARAMS = %i[amount attachment_signed_id bank_receipt_signed_id].freeze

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

          raw_inputs = {
            amount: amount,
            attachment_signed_id: attachment_signed_id,
            bank_receipt_signed_id: bank_receipt_signed_id,
            vehicle_id: vehicle_id,
            calculation_date: calculation_date,
            departure: departure,
            arrival: arrival,
            distance: distance,
            return_trip: return_trip,
            quota_capitale: quota_capitale,
            carburante: carburante,
            pneumatici: pneumatici,
            manutenzione: manutenzione
          }
          validate_expense_type_params!(expense, raw_inputs)

          attrs = {}
          attrs[:purpose] = purpose unless purpose.nil?
          attrs[:date] = parse_date!(date, field_name: "date") unless date.nil?
          attrs[:requested_amount] = requested_amount unless requested_amount.nil?

          if expense.car?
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
          else
            attrs[:amount] = amount unless amount.nil?
            attachment_blob = attachment_signed_id.present? ? resolve_unattached_blob!(attachment_signed_id, label: "attachment", user: user) : nil
            bank_receipt_blob = bank_receipt_signed_id.present? ? resolve_unattached_blob!(bank_receipt_signed_id, label: "bank_receipt", user: user) : nil
          end

          previous_amount = expense.amount
          expense.assign_attributes(attrs)

          if expense.car?
            expected_amount = compute_car_amount(
              quota_capitale: expense.quota_capitale || 0,
              carburante: expense.carburante || 0,
              pneumatici: expense.pneumatici || 0,
              manutenzione: expense.manutenzione || 0,
              distance: expense.distance || 0,
              return_trip: expense.return_trip?
            )
            if expected_amount <= 0 || expected_amount > MAX_DECIMAL_AMOUNT
              raise McpToolError, "Computed car expense amount (€#{expected_amount}) must be between €0.01 and €#{MAX_DECIMAL_AMOUNT}"
            end

            effective_requested =
              if requested_amount.nil? && (expense.requested_amount.blank? || expense.requested_amount == previous_amount)
                expected_amount
              else
                expense.requested_amount
              end
            ensure_requested_amount_within_amount!(amount: expected_amount, requested_amount: effective_requested)
          else
            ensure_requested_amount_within_amount!(amount: expense.amount, requested_amount: expense.requested_amount)
            expense.attachment.attach(attachment_blob) if attachment_blob
            expense.bank_receipt_attachment.attach(bank_receipt_blob) if bank_receipt_blob
          end

          saved, warnings = capture_new_notes(reimboursement) { expense.save }
          if saved
            json_response(expense: serialize_expense(expense.reload), warnings: warnings)
          else
            error_response(
              "Unable to update expense",
              errors: expense.errors.map { |err| { field: err.attribute.to_s, message: err.full_message } }
            )
          end
        end
      end

      def self.validate_expense_type_params!(expense, raw_inputs)
        forbidden = expense.car? ? NON_CAR_ONLY_PARAMS : CAR_ONLY_PARAMS
        provided_forbidden = forbidden.select { |key| !raw_inputs[key].nil? }
        return if provided_forbidden.empty?

        kind = expense.car? ? "car" : "non-car"
        raise McpToolError, "Cannot update #{provided_forbidden.join(', ')} on a #{kind} expense"
      end
    end
  end
end
