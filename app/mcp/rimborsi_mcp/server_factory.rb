module RimborsiMcp
  module ServerFactory
    TOOLS = [
      RimborsiMcp::Tools::GetUserContextTool,
      RimborsiMcp::Tools::ListActiveFundsTool,
      RimborsiMcp::Tools::ListReimbursementsTool,
      RimborsiMcp::Tools::GetReimbursementTool,
      RimborsiMcp::Tools::CreateUploadUrlTool,
      RimborsiMcp::Tools::ParseElectronicInvoiceTool,
      RimborsiMcp::Tools::CreateReimbursementDraftTool,
      RimborsiMcp::Tools::UpdateReimbursementDraftTool,
      RimborsiMcp::Tools::AddExpenseTool,
      RimborsiMcp::Tools::AddCarExpenseTool,
      RimborsiMcp::Tools::UpdateExpenseTool,
      RimborsiMcp::Tools::DeleteExpenseTool,
      RimborsiMcp::Tools::ValidateReimbursementTool,
      RimborsiMcp::Tools::AddNoteTool,
      RimborsiMcp::Tools::CreateBankAccountTool,
      RimborsiMcp::Tools::CreateVehicleTool
    ].freeze

    PROMPTS = [
      RimborsiMcp::Prompts::CreateReimbursementFromDocuments
    ].freeze

    SERVER_INSTRUCTIONS = <<~INSTRUCTIONS.strip
      Rimborsi MCP creates and manages reimbursement drafts only; final submission to administrators happens exclusively on the web portal.
      1) Onboarding: if `get_user_context` shows no bank accounts, ask for IBAN and holder details, show them back for explicit confirmation, and call `create_bank_account(confirmed: true)`. If a mileage expense is needed and no matching vehicle exists, call `create_vehicle`.
      2) Direct Upload: upload local files using `curl -X PUT --data-binary @<file> -H "Content-Type: <content_type>" "<upload_url>"` (never use `-d` or `-F`).
      3) Expense purpose: keep `purpose` concise and descriptive (e.g. 'Biglietto treno Bari - Milano', 'Pernottamento hotel'). Do not include invoice, receipt, or document numbers or filenames in `purpose`, as those details belong in the attached file.
      4) Replies: use `add_note` to answer administrator requests on non-draft reimbursements (e.g. in 'waiting' status).
    INSTRUCTIONS

    def self.build(server_context:)
      MCP::Server.new(
        name: "rimborsi",
        version: Rimborsi::VERSION,
        instructions: SERVER_INSTRUCTIONS,
        tools: TOOLS,
        prompts: PROMPTS,
        server_context: server_context
      )
    end
  end
end
