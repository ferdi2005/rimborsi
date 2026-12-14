module RimborsiMcp
  module Tools
    class AddCarExpenseTool < BaseTool
      tool_name "add_car_expense"
      description "Adds a mileage (car) expense to an editable reimbursement. The amount is computed server-side from the 4 ACI rate components (quota_capitale, carburante, pneumatici, manutenzione) and distance. You can inspect latest_rates from get_user_context or, if updated rates are needed and a browser is available, guide the user to log into the ACI Costi Chilometrici portal with SPID to extract the 4 rates."
      input_schema(
        properties: {
          reimbursement_id: { type: "integer", description: "ID of the editable reimbursement." },
          purpose: { type: "string", maxLength: 2000, description: "Trip purpose / description." },
          date: { type: "string", description: "Trip date in YYYY-MM-DD format." },
          vehicle_id: { type: "integer", description: "Vehicle ID owned by the authenticated user." },
          calculation_date: { type: "string", description: "ACI rate calculation reference date in YYYY-MM-DD format." },
          departure: { type: "string", maxLength: 255, description: "Departure city." },
          arrival: { type: "string", maxLength: 255, description: "Arrival city." },
          distance: { type: "integer", minimum: 1, maximum: MAX_DISTANCE_KM, description: "One-way distance in km." },
          return_trip: { type: "boolean", description: "True if round trip (doubles the distance)." },
          quota_capitale: { type: "number", minimum: 0, maximum: MAX_DECIMAL_RATE, description: "ACI capital share rate (EUR/km)." },
          carburante: { type: "number", minimum: 0, maximum: MAX_DECIMAL_RATE, description: "ACI fuel share rate (EUR/km)." },
          pneumatici: { type: "number", minimum: 0, maximum: MAX_DECIMAL_RATE, description: "ACI tires share rate (EUR/km)." },
          manutenzione: { type: "number", minimum: 0, maximum: MAX_DECIMAL_RATE, description: "ACI maintenance share rate (EUR/km)." },
          requested_amount: { type: "number", minimum: 0.01, maximum: MAX_DECIMAL_AMOUNT, description: "Optional requested amount (defaults to computed amount; cannot exceed computed amount)." },
          idempotency_key: { type: "string", maxLength: 255, description: "Optional idempotency key to prevent duplicate car expenses on retries." }
        },
        required: %w[reimbursement_id purpose date vehicle_id calculation_date departure arrival distance return_trip quota_capitale carburante pneumatici manutenzione]
      )

      def self.call(reimbursement_id:, purpose:, date:, vehicle_id:, calculation_date:, departure:, arrival:, distance:, return_trip:, quota_capitale:, carburante:, pneumatici:, manutenzione:, requested_amount: nil, idempotency_key: nil, server_context:)
        handle_mcp_errors do
          require_scope!(server_context, "reimbursements:write")
          user = current_user(server_context)

          reimboursement = find_user_reimbursement!(user, reimbursement_id)
          ensure_reimbursement_editable!(reimboursement)
          vehicle = user.vehicles.find(vehicle_id)

          parsed_date = parse_date!(date, field_name: "date")
          parsed_calc_date = parse_date!(calculation_date, field_name: "calculation_date")

          expected_amount = compute_car_amount(
            quota_capitale: quota_capitale,
            carburante: carburante,
            pneumatici: pneumatici,
            manutenzione: manutenzione,
            distance: distance,
            return_trip: return_trip
          )
          if expected_amount <= 0 || expected_amount > MAX_DECIMAL_AMOUNT
            raise McpToolError, "Computed car expense amount (€#{expected_amount}) must be between €0.01 and €#{MAX_DECIMAL_AMOUNT}"
          end
          ensure_requested_amount_within_amount!(amount: expected_amount, requested_amount: requested_amount)

          req_params = {
            reimbursement_id: reimboursement.id,
            purpose: purpose,
            date: parsed_date.iso8601,
            vehicle_id: vehicle.id,
            calculation_date: parsed_calc_date.iso8601,
            departure: departure,
            arrival: arrival,
            distance: distance,
            return_trip: return_trip,
            quota_capitale: quota_capitale.to_f,
            carburante: carburante.to_f,
            pneumatici: pneumatici.to_f,
            manutenzione: manutenzione.to_f,
            requested_amount: requested_amount&.to_f
          }

          with_idempotency(user, idempotency_key, request_params: req_params) do
            expense = reimboursement.expenses.build(
              car: true,
              purpose: purpose,
              date: parsed_date,
              vehicle: vehicle,
              calculation_date: parsed_calc_date,
              departure: departure,
              arrival: arrival,
              distance: distance,
              return_trip: return_trip,
              quota_capitale: quota_capitale,
              carburante: carburante,
              pneumatici: pneumatici,
              manutenzione: manutenzione,
              requested_amount: requested_amount
            )

            if expense.save
              { expense: serialize_expense(expense.reload) }
            else
              {
                _skip_idempotency: true,
                error: "Unable to add car expense",
                errors: expense.errors.map { |err| { field: err.attribute.to_s, message: err.full_message } }
              }
            end
          end
        end
      end
    end
  end
end
