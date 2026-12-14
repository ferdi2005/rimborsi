module RimborsiMcp
  module Prompts
    class CreateReimbursementFromDocuments < MCP::Prompt
      prompt_name "create_reimbursement_from_documents"
      description "Step-by-step workflow to onboard missing bank account/vehicle, create and validate a reimbursement draft from local receipts, electronic invoices, or mileage trips, and hand back the web URL for final submission."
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
          Follow this workflow to prepare and validate a reimbursement draft using the Rimborsi MCP tools (final submission is always done by the user on the web portal):

          1. Load context and handle first-time onboarding:
             - Call `get_user_context` to inspect the user's bank accounts (default flag), vehicles (with `latest_rates`), allowed roles, `allowed_vehicle_categories`, and `allowed_fuel_types`.
             - If `bank_accounts` is empty, ask the user for their IBAN, account holder name (and BIC/SWIFT if non-Italian, plus optional bank name/address), repeat IBAN and holder for explicit confirmation, and call `create_bank_account(confirmed: true)`.
             - If a mileage expense is requested and no matching vehicle exists in `vehicles`, ask the missing details (friendly name, category, fuel type, brand, model) and call `create_vehicle`.
             - Call `list_active_funds` to see available funds and optionally `list_reimbursements` to match naming conventions for past projects.

          2. Upload local documents via Direct Upload (never paste base64 file contents):
             - For each receipt, PDF, image, `.xml`, or `.xml.p7m`, compute its exact byte size and Base64 MD5 digest locally (e.g. `wc -c < file` and `openssl md5 -binary file | base64`).
             - Call `create_upload_url(filename, content_type, byte_size, checksum, purpose)` where `purpose` is `"attachment"` or `"bank_receipt"`.
             - Upload the raw binary file directly using `curl -X PUT --data-binary @<file> -H "Content-Type: <content_type>" "<upload_url>"` (do NOT use `-d` or `-F`, which alter binary bytes).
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
             - Write concise, descriptive `purpose` values (e.g. "Biglietto treno Bari - Milano", "Pernottamento hotel"); never append invoice or receipt numbers (e.g. "(fattura ...)") or filenames, because the attached document already carries them.

          6. Validate and hand back the draft URL (no automatic submission):
             - Call `validate_reimbursement(reimbursement_id)`.
             - Fix any reported validation errors if possible, or ask the user for missing information.
             - Present a clear summary (fund, project, role, IBAN, list of expenses, total amount, any duplicate-file warnings) together with the direct web URL of the draft so the user can review and submit it manually on the web portal.
             - If the user wants to reply to an administrator note on a reimbursement already in `waiting` or `created` status, use `add_note`.
        PROMPT

        instructions = "#{instructions}\nUser context / notes:\n#{extra_notes}" if extra_notes.present?

        MCP::Prompt::Result.new(
          description: "Guided workflow for automated reimbursement draft creation",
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
