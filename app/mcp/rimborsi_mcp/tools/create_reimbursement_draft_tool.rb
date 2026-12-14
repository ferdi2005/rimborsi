module RimborsiMcp
  module Tools
    class CreateReimbursementDraftTool < BaseTool
      tool_name "create_reimbursement_draft"
      description "Creates a new reimbursement always in 'draft' status for the authenticated user. Defaults bank_account_id to the user's default bank account if omitted."
      input_schema(
        properties: {
          fund_id: { type: "integer", description: "ID of an active fund." },
          project: { type: "string", maxLength: 255, description: "Project or activity name (max 255 chars)." },
          role: { type: "string", enum: Reimboursement.roles.keys, description: "Requester role." },
          role_other: { type: "string", maxLength: 255, description: "Required when role is 'event_co_organizer' or 'other'." },
          bank_account_id: { type: "integer", description: "Bank account ID owned by the user (defaults to default account)." },
          initial_note: { type: "string", maxLength: 5000, description: "Optional initial note attached to the draft." },
          idempotency_key: { type: "string", maxLength: 255, description: "Optional idempotency key to prevent duplicate drafts on network retries." }
        },
        required: []
      )

      def self.call(fund_id: nil, project: nil, role: nil, role_other: nil, bank_account_id: nil, initial_note: nil, idempotency_key: nil, server_context:)
        handle_mcp_errors do
          require_scope!(server_context, "reimbursements:write")
          user = current_user(server_context)

          validate_role!(role)
          validate_role_other!(role, role_other)
          fund = fund_id.present? ? resolve_active_fund!(fund_id) : nil
          bank_account =
            if bank_account_id.present?
              resolve_user_bank_account!(user, bank_account_id)
            else
              user.default_bank_account
            end

          req_params = {
            fund_id: fund&.id,
            project: project,
            role: role,
            role_other: role_other,
            bank_account_id: bank_account&.id,
            initial_note: initial_note
          }

          with_idempotency(user, idempotency_key, request_params: req_params) do
            reimboursement = user.reimboursements.build(
              status: "draft",
              fund: fund,
              project: project,
              role: role,
              role_other: role_other,
              bank_account: bank_account
            )

            if reimboursement.save
              if initial_note.present?
                reimboursement.notes.create!(user: user, text: initial_note.to_s.strip)
              end
              { reimbursement: serialize_reimbursement(reimboursement.reload, server_context, include_expenses: true) }
            else
              {
                _skip_idempotency: true,
                error: "Unable to create reimbursement draft",
                errors: collect_validation_errors(reimboursement)
              }
            end
          end
        end
      end
    end
  end
end
