module RimborsiMcp
  module Tools
    class UpdateReimbursementDraftTool < BaseTool
      tool_name "update_reimbursement_draft"
      description "Updates metadata (fund, project, role, role_other, bank_account_id) of an editable reimbursement owned by the authenticated user."
      input_schema(
        properties: {
          reimbursement_id: { type: "integer", description: "ID of the reimbursement to update." },
          fund_id: { type: "integer", description: "ID of an active fund." },
          project: { type: "string", maxLength: 255, description: "Project or activity name (max 255 chars)." },
          role: { type: "string", enum: Reimboursement.roles.keys, description: "Requester role." },
          role_other: { type: "string", maxLength: 255, description: "Required when role is 'event_co_organizer' or 'other'." },
          bank_account_id: { type: "integer", description: "Bank account ID owned by the user." }
        },
        required: [ "reimbursement_id" ]
      )

      def self.call(reimbursement_id:, fund_id: nil, project: nil, role: nil, role_other: nil, bank_account_id: nil, server_context:)
        handle_mcp_errors do
          require_scope!(server_context, "reimbursements:write")
          user = current_user(server_context)

          reimboursement = find_user_reimbursement!(user, reimbursement_id)
          ensure_reimbursement_editable!(reimboursement)

          effective_role = role.nil? ? reimboursement.role : role
          effective_role_other = role_other.nil? ? reimboursement.role_other : role_other

          attrs = {}
          attrs[:fund] = resolve_active_fund!(fund_id) unless fund_id.nil?
          attrs[:project] = project unless project.nil?
          unless role.nil?
            validate_role!(role)
            attrs[:role] = role
            attrs[:role_other] = nil unless role.to_s.in?(ROLES_REQUIRING_OTHER)
          end
          unless role_other.nil?
            validate_role_other!(effective_role, role_other)
            attrs[:role_other] = role_other
          end
          if role_other.nil? && role.present? && role.to_s.in?(ROLES_REQUIRING_OTHER)
            validate_role_other!(effective_role, effective_role_other)
          end
          attrs[:bank_account] = resolve_user_bank_account!(user, bank_account_id) unless bank_account_id.nil?

          if reimboursement.update(attrs)
            json_response(reimbursement: serialize_reimbursement(reimboursement.reload, server_context, include_expenses: true))
          else
            error_response("Unable to update reimbursement", errors: collect_validation_errors(reimboursement))
          end
        end
      end
    end
  end
end
