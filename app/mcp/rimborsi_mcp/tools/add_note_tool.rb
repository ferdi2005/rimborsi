module RimborsiMcp
  module Tools
    class AddNoteTool < BaseTool
      tool_name "add_note"
      description "Adds a reply note from the authenticated user to a non-draft reimbursement (for example to answer admin questions on a 'waiting' reimbursement). Cannot change reimbursement status."
      input_schema(
        properties: {
          reimbursement_id: { type: "integer", description: "ID of the non-draft reimbursement owned by the user." },
          text: { type: "string", minLength: 1, maxLength: 5000, description: "Note text." },
          idempotency_key: { type: "string", maxLength: 255, description: "Optional idempotency key to prevent duplicate notes on retries." }
        },
        required: %w[reimbursement_id text]
      )

      def self.call(reimbursement_id:, text:, idempotency_key: nil, server_context:)
        handle_mcp_errors do
          require_scope!(server_context, "reimbursements:write")
          user = current_user(server_context)

          reimboursement = find_user_reimbursement!(user, reimbursement_id)
          if reimboursement.status_draft?
            raise McpToolError, "Cannot add notes to a draft reimbursement"
          end

          cleaned_text = text.to_s.strip
          if cleaned_text.blank?
            raise McpToolError, "Note text cannot be blank"
          end

          req_params = { reimbursement_id: reimbursement_id, text: cleaned_text }
          with_idempotency(user, idempotency_key, request_params: req_params) do
            note = reimboursement.notes.build(user: user, text: cleaned_text)
            if note.save
              {
                note: {
                  id: note.id,
                  reimbursement_id: reimboursement.id,
                  text: note.text,
                  created_at: note.created_at&.iso8601
                }
              }
            else
              {
                _skip_idempotency: true,
                error: "Unable to add note",
                errors: note.errors.map { |err| { field: err.attribute.to_s, message: err.full_message } }
              }
            end
          end
        end
      end
    end
  end
end
