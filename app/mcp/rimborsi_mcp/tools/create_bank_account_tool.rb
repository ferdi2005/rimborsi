module RimborsiMcp
  module Tools
    class CreateBankAccountTool < BaseTool
      tool_name "create_bank_account"
      description "Creates a bank account for the authenticated user (useful during first-time onboarding when get_user_context shows no bank accounts). Only call with confirmed: true after showing IBAN and account holder to the user and getting explicit confirmation."
      input_schema(
        properties: {
          iban: { type: "string", maxLength: 50, description: "IBAN (spaces allowed, normalized uppercase)." },
          owner: { type: "string", minLength: 2, maxLength: 100, description: "Account holder full name." },
          confirmed: { type: "boolean", description: "Must be true after explicit user confirmation of IBAN and holder." },
          bank_name: { type: "string", minLength: 2, maxLength: 100, description: "Optional bank name." },
          bic_swift: { type: "string", maxLength: 20, description: "BIC/SWIFT code (required for non-Italian IBANs)." },
          address: { type: "string", maxLength: 255, description: "Optional holder street address." },
          cap: { type: "string", maxLength: 20, description: "Optional postal code." },
          town: { type: "string", maxLength: 100, description: "Optional city/town." },
          fiscal_code: { type: "string", maxLength: 32, description: "Optional holder fiscal code." },
          default: { type: "boolean", description: "Set as default bank account (defaults to true if the user has no bank accounts yet)." },
          idempotency_key: { type: "string", maxLength: 255, description: "Optional idempotency key." }
        },
        required: %w[iban owner confirmed]
      )

      def self.call(iban:, owner:, confirmed:, bank_name: nil, bic_swift: nil, address: nil, cap: nil,
                    town: nil, fiscal_code: nil, default: nil, idempotency_key: nil, server_context:)
        handle_mcp_errors do
          require_scope!(server_context, "reimbursements:write")
          user = current_user(server_context)

          unless confirmed == true
            raise McpToolError, "Explicit user confirmation is required (confirmed: true) before creating a bank account"
          end

          is_default = default.nil? ? user.bank_accounts.none? : default
          req_params = {
            iban: iban.to_s.gsub(/\s+/, "").upcase,
            owner: owner,
            bank_name: bank_name,
            bic_swift: bic_swift.to_s.gsub(/\s+/, "").upcase.presence,
            address: address,
            cap: cap,
            town: town,
            fiscal_code: fiscal_code,
            default: is_default
          }

          with_idempotency(user, idempotency_key, request_params: req_params) do
            account = user.bank_accounts.build(req_params)
            if account.save
              {
                bank_account: {
                  id: account.id,
                  owner: account.owner,
                  iban: account.iban,
                  bank_name: account.bank_name,
                  bic_swift: account.bic_swift,
                  default: account.default?
                }
              }
            else
              {
                _skip_idempotency: true,
                error: "Unable to create bank account",
                errors: account.errors.map { |err| { field: err.attribute.to_s, message: err.full_message } }
              }
            end
          end
        end
      end
    end
  end
end
