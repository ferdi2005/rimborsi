module RimborsiMcp
  module Tools
    class GetUserContextTool < BaseTool
      tool_name "get_user_context"
      description "Returns the authenticated user profile, bank accounts (with default flag), vehicles (with latest ACI mileage rates), and allowed reimbursement roles."
      input_schema(
        properties: {},
        required: []
      )

      def self.call(server_context:)
        handle_mcp_errors do
          require_scope!(server_context, "reimbursements:read")
          user = current_user(server_context)

          vehicles = user.vehicles.order(:id).to_a
          latest_rates_map = Vehicle.latest_rates_for(vehicles)
          role_labels = Reimboursement.role_translations

          json_response(
            user: {
              id: user.id,
              email: user.email,
              name: user.name,
              surname: user.surname,
              fiscal_code: user.fiscal_code,
              locale: user.locale
            },
            bank_accounts: user.bank_accounts.order(:id).map do |ba|
              {
                id: ba.id,
                owner: ba.owner,
                iban: ba.iban,
                bank_name: ba.bank_name,
                bic_swift: ba.bic_swift,
                default: ba.default?
              }
            end,
            vehicles: vehicles.map do |v|
              {
                id: v.id,
                name: v.name,
                display_name: v.display_name,
                brand: v.brand,
                model: v.model,
                category: v.vehicle_category,
                category_label: v.category_label,
                fuel_type: v.fuel_type,
                fuel_label: v.fuel_label,
                default: v.default?,
                latest_rates: latest_rates_map[v.id]&.transform_values { |val| val&.to_f } || {}
              }
            end,
            allowed_roles: Reimboursement.roles.keys.map do |role_key|
              {
                key: role_key,
                label: role_labels[role_key],
                requires_role_other: role_key.in?(%w[event_co_organizer other]),
                requires_bank_receipt_on_expenses: role_key == "employee_collaborator"
              }
            end,
            allowed_vehicle_categories: Vehicle.vehicle_categories.keys.map do |cat_key|
              {
                key: cat_key,
                label: Vehicle.new(vehicle_category: cat_key).category_label
              }
            end,
            allowed_fuel_types: Vehicle.fuel_types.keys.map do |fuel_key|
              {
                key: fuel_key,
                label: Vehicle.new(fuel_type: fuel_key).fuel_label
              }
            end
          )
        end
      end
    end
  end
end
