module RimborsiMcp
  module Tools
    class CreateVehicleTool < BaseTool
      tool_name "create_vehicle"
      description "Creates a vehicle for the authenticated user (useful during onboarding before adding a mileage expense). Check allowed_vehicle_categories and allowed_fuel_types in get_user_context."
      input_schema(
        properties: {
          name: { type: "string", minLength: 2, maxLength: 100, description: "Friendly vehicle name (e.g. 'Auto personale')." },
          vehicle_category: { type: "string", enum: Vehicle.vehicle_categories.keys, description: "Vehicle category enum key." },
          fuel_type: { type: "string", enum: Vehicle.fuel_types.keys, description: "Fuel type enum key." },
          brand: { type: "string", minLength: 1, maxLength: 50, description: "Vehicle brand (e.g. 'Fiat')." },
          model: { type: "string", minLength: 1, maxLength: 50, description: "Vehicle model (e.g. 'Panda')." },
          default: { type: "boolean", description: "Set as default vehicle (defaults to true if the user has no vehicles yet)." },
          idempotency_key: { type: "string", maxLength: 255, description: "Optional idempotency key." }
        },
        required: %w[name vehicle_category fuel_type brand model]
      )

      def self.call(name:, vehicle_category:, fuel_type:, brand:, model:, default: nil, idempotency_key: nil, server_context:)
        handle_mcp_errors do
          require_scope!(server_context, "reimbursements:write")
          user = current_user(server_context)

          is_default = default.nil? ? user.vehicles.none? : default
          req_params = {
            name: name,
            vehicle_category: vehicle_category,
            fuel_type: fuel_type,
            brand: brand,
            model: model,
            default: is_default
          }

          with_idempotency(user, idempotency_key, request_params: req_params) do
            vehicle = user.vehicles.build(req_params)
            if vehicle.save
              {
                vehicle: {
                  id: vehicle.id,
                  name: vehicle.name,
                  display_name: vehicle.display_name,
                  brand: vehicle.brand,
                  model: vehicle.model,
                  category: vehicle.vehicle_category,
                  category_label: vehicle.category_label,
                  fuel_type: vehicle.fuel_type,
                  fuel_label: vehicle.fuel_label,
                  default: vehicle.default?
                }
              }
            else
              {
                _skip_idempotency: true,
                error: "Unable to create vehicle",
                errors: vehicle.errors.map { |err| { field: err.attribute.to_s, message: err.full_message } }
              }
            end
          end
        end
      end
    end
  end
end
