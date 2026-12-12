module RimborsiMcp
  module Prompts
    class CreateReimbursementFromDocuments < MCP::Prompt
      prompt_name "create_reimbursement_from_documents"
      description "Step-by-step workflow to create, validate, and submit a reimbursement from local receipts, electronic invoices, or mileage trips."
      arguments [
        MCP::Prompt::Argument.new(
          name: "notes",
          description: "Optional user instructions, folder path, project name, or context for the reimbursement.",
          required: false
        )
      ]

      def self.template(args, server_context:)
        extra_notes = args[:notes].presence || args["notes"].presence
        instructions = <<~PROMPT
          Follow this workflow to prepare and submit a reimbursement using the Rimborsi MCP tools:

          1. Load context:
             - Call `get_user_context` to inspect the user's bank accounts (default flag), vehicles (with `latest_rates`), and allowed roles.
             - Call `list_active_funds` to see available funds.
             - Optionally call `list_reimbursements` to match naming conventions for past projects.

          2. Upload local documents via Direct Upload (never paste base64 file contents):
             - For each receipt, PDF, image, `.xml`, or `.xml.p7m`, compute its exact byte size and Base64 MD5 digest locally (e.g. `wc -c < file` and `openssl md5 -binary file | base64`).
             - Call `create_upload_url(filename, content_type, byte_size, checksum, purpose)` where `purpose` is `"attachment"` or `"bank_receipt"`.
             - Upload the binary file directly using `curl -X PUT` to the returned `upload_url` with the exact returned `headers`.
             - For `.xml` or `.xml.p7m` electronic invoices, call `parse_electronic_invoice(blob_signed_id)` to extract supplier, date, and total amount.

          3. Check role-specific requirements:
             - If the selected role is `employee_collaborator`, every non-car expense MUST have both `attachment_signed_id` and `bank_receipt_signed_id`.
             - If the selected role is `event_co_organizer` or `other`, ask/fill `role_other`.

          4. Handle mileage (car) expenses:
             - Check `latest_rates` on the user's vehicle from `get_user_context`.
             - If `latest_rates` are missing or the user wants updated ACI rates for `calculation_date` and you have an integrated browser tool, open the ACI Costi Chilometrici portal in the browser, ask the user to authenticate with SPID, and extract the 4 rate components (`quota_capitale`, `carburante`, `pneumatici`, `manutenzione`).
             - Call `add_car_expense` with the 4 rates, `distance`, and `return_trip` (the server computes the final EUR amount).

          5. Build the draft:
             - Call `create_reimbursement_draft` (always creates in `draft` status, pass an `idempotency_key` if retrying).
             - Add each expense with `add_expense` or `add_car_expense` (use `idempotency_key` to avoid duplicates).

          6. Validate and confirm before submitting:
             - Call `validate_reimbursement(reimbursement_id)`.
             - Fix any reported validation errors if possible, or ask the user for missing information.
             - Present a clear summary (fund, project, role, IBAN, list of expenses, total amount, any duplicate-file warnings, and the draft URL).
             - Wait for explicit user confirmation before calling `submit_reimbursement(reimbursement_id, confirmed: true)`.
        PROMPT

        instructions = "#{instructions}\nUser context / notes:\n#{extra_notes}" if extra_notes.present?

        MCP::Prompt::Result.new(
          description: "Guided workflow for automated reimbursement creation",
          messages: [
            MCP::Prompt::Message.new(
              role: "user",
              content: MCP::Content::Text.new(instructions.strip)
            )
          ]
        )
      end
    end
  end
end
