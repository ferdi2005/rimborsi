module RimborsiMcp
  module Tools
    class GetReimbursementTool < BaseTool
      tool_name "get_reimbursement"
      description "Returns full details of a reimbursement owned by the authenticated user, including expenses, attachment metadata, and notes."
      input_schema(
        properties: {
          reimbursement_id: { type: "integer", description: "ID of the reimbursement." }
        },
        required: [ "reimbursement_id" ]
      )

      def self.call(reimbursement_id:, server_context:)
        handle_mcp_errors do
          require_scope!(server_context, "reimbursements:read")
          user = current_user(server_context)

          reimboursement = user.reimboursements
                               .includes(:fund, :bank_account, :notes, expenses: [ :vehicle, { attachment_attachment: :blob, bank_receipt_attachment_attachment: :blob, pdf_attachment_attachment: :blob } ])
                               .find(reimbursement_id)

          json_response(reimbursement: serialize_reimbursement(reimboursement, server_context, include_expenses: true))
        end
      end
    end
  end
end
