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
      RimborsiMcp::Tools::SubmitReimbursementTool
    ].freeze

    PROMPTS = [
      RimborsiMcp::Prompts::CreateReimbursementFromDocuments
    ].freeze

    def self.build(server_context:)
      MCP::Server.new(
        name: "rimborsi",
        version: Rimborsi::VERSION,
        tools: TOOLS,
        prompts: PROMPTS,
        server_context: server_context
      )
    end
  end
end
