require "test_helper"
require "digest"
require "base64"
require "uri"

class McpControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    @admin_user = users(:two)
    @fund = funds(:one)
    @bank_account = bank_accounts(:one)
    @bank_account.update_column(:default, true)
    @vehicle = vehicles(:one)

    @token, @raw_token = ApiToken.generate_for!(user: @user, name: "Integration Test Token")
  end

  test "authentication enforces bearer token, active token, active user, and does not create session" do
    post "/mcp", params: initialize_payload, headers: json_headers
    assert_response :unauthorized
    assert_match(/Bearer/, response.headers["WWW-Authenticate"])

    post "/mcp", params: initialize_payload, headers: auth_headers("rmb_invalid_token_123456")
    assert_response :unauthorized

    @token.revoke!
    post "/mcp", params: initialize_payload, headers: auth_headers(@raw_token)
    assert_response :unauthorized

    _, expired_raw = ApiToken.generate_for!(user: @user, name: "Expired", expires_at: 1.minute.ago)
    post "/mcp", params: initialize_payload, headers: auth_headers(expired_raw)
    assert_response :unauthorized

    fresh_token, fresh_raw = ApiToken.generate_for!(user: @user, name: "Fresh")
    @user.update!(active: false)
    post "/mcp", params: initialize_payload, headers: auth_headers(fresh_raw)
    assert_response :unauthorized
    @user.update!(active: true)

    assert_nil fresh_token.reload.last_used_at
    post "/mcp", params: initialize_payload, headers: auth_headers(fresh_raw)
    assert_response :success
    assert_not_nil fresh_token.reload.last_used_at
    assert_nil cookies["_rimborsi_session"]
  end

  test "GET and DELETE return 405 for authenticated clients and 401 otherwise" do
    get "/mcp"
    assert_response :unauthorized

    get "/mcp", headers: { "Authorization" => "Bearer #{@raw_token}" }
    assert_response :method_not_allowed

    delete "/mcp", headers: { "Authorization" => "Bearer #{@raw_token}" }
    assert_response :method_not_allowed
  end

  test "invalid JSON returns 400 parse error and notifications return 202" do
    post "/mcp", params: "{not-json", headers: auth_headers(@raw_token)
    assert_response :bad_request
    parsed = JSON.parse(response.body)
    assert_equal(-32700, parsed.dig("error", "code"))

    notification = { jsonrpc: "2.0", method: "notifications/initialized" }.to_json
    post "/mcp", params: notification, headers: auth_headers(@raw_token)
    assert_response :accepted
  end

  test "tools/list and prompts/get expose expected schema without deprecated fields" do
    tools_res = mcp_rpc("tools/list")
    tools = tools_res.dig("result", "tools")
    tool_names = tools.map { |t| t["name"] }

    assert_equal 14, tool_names.size
    assert_not_includes tool_names, "preview_car_expense"

    %w[add_expense add_car_expense update_expense].each do |expense_tool|
      tool = tools.find { |t| t["name"] == expense_tool }
      props = tool.dig("inputSchema", "properties").keys
      assert_not_includes props, "fund_id", "#{expense_tool} must not expose fund_id"
      assert_not_includes props, "project", "#{expense_tool} must not expose project"
    end

    prompts_res = mcp_rpc("prompts/list")
    prompt_names = prompts_res.dig("result", "prompts").map { |p| p["name"] }
    assert_includes prompt_names, "create_reimbursement_from_documents"

    prompt_get = mcp_rpc("prompts/get", { name: "create_reimbursement_from_documents", arguments: { notes: "~/viaggio" } })
    prompt_text = prompt_get.dig("result", "messages", 0, "content", "text")
    assert_includes prompt_text, "SPID"
    assert_includes prompt_text, "ACI"
    assert_includes prompt_text, "~/viaggio"
  end

  test "full end-to-end reimbursement creation with direct upload, idempotency, validation, and submission" do
    user_ctx = call_tool("get_user_context")
    assert_equal @user.email, user_ctx.dig("user", "email")
    assert_equal @bank_account.id, user_ctx["bank_accounts"].find { |b| b["default"] }["id"]

    funds = call_tool("list_active_funds")
    assert_includes funds["funds"].map { |f| f["id"] }, @fund.id

    pdf_bytes = "%PDF-1.4\n1 0 obj\n<<>>\nendobj\ntrailer\n<<>>\n%%EOF\n"
    signed_id = direct_upload!(filename: "ricevuta.pdf", content_type: "application/pdf", bytes: pdf_bytes)

    draft1 = call_tool("create_reimbursement_draft", {
      fund_id: @fund.id,
      project: "itWikiCon 2026",
      role: "volunteer",
      initial_note: "Creato via MCP",
      idempotency_key: "draft-key-1"
    })
    reimb_id = draft1.dig("reimbursement", "id")
    assert_equal "draft", draft1.dig("reimbursement", "status")
    assert_equal @bank_account.id, draft1.dig("reimbursement", "bank_account", "id")

    draft_replay = call_tool("create_reimbursement_draft", {
      fund_id: @fund.id,
      project: "itWikiCon 2026",
      role: "volunteer",
      idempotency_key: "draft-key-1"
    })
    assert_equal reimb_id, draft_replay.dig("reimbursement", "id")
    assert_equal true, draft_replay["idempotent_replay"]

    exp1 = call_tool("add_expense", {
      reimbursement_id: reimb_id,
      purpose: "Biglietto treno Bari - Milano",
      date: "2026-11-20",
      amount: 89.50,
      attachment_signed_id: signed_id,
      idempotency_key: "exp-key-1"
    })
    expense_data = exp1["expense"]
    assert_equal 89.5, expense_data["amount"]
    assert_not expense_data.key?("fund_id")
    assert_not expense_data.key?("project")

    exp_replay = call_tool("add_expense", {
      reimbursement_id: reimb_id,
      purpose: "Biglietto treno Bari - Milano",
      date: "2026-11-20",
      amount: 89.50,
      attachment_signed_id: signed_id,
      idempotency_key: "exp-key-1"
    })
    assert_equal expense_data["id"], exp_replay.dig("expense", "id")
    assert_equal true, exp_replay["idempotent_replay"]

    validation = call_tool("validate_reimbursement", { reimbursement_id: reimb_id })
    assert_equal true, validation["valid"]
    assert_equal 89.5, validation.dig("summary", "total_amount")
    assert_equal "draft", Reimboursement.find(reimb_id).status

    unconfirmed = call_tool_raw("submit_reimbursement", { reimbursement_id: reimb_id, confirmed: false })
    assert_equal true, unconfirmed.dig("result", "isError")

    submitted = call_tool("submit_reimbursement", { reimbursement_id: reimb_id, confirmed: true })
    assert_equal "created", submitted.dig("reimbursement", "status")
    assert_equal "created", Reimboursement.find(reimb_id).status

    fetched = call_tool("get_reimbursement", { reimbursement_id: reimb_id })
    assert_equal 1, fetched.dig("reimbursement", "expenses").size

    listed = call_tool("list_reimbursements", { statuses: [ "created" ] })
    assert_includes listed["reimbursements"].map { |r| r["id"] }, reimb_id
  end

  test "employee_collaborator requires bank_receipt_attachment and can attach it via update_expense" do
    draft = call_tool("create_reimbursement_draft", {
      fund_id: @fund.id,
      project: "Progetto collaboratore",
      role: "employee_collaborator"
    })
    reimb_id = draft.dig("reimbursement", "id")

    invoice_signed_id = direct_upload!(filename: "fattura.pdf", content_type: "application/pdf", bytes: "%PDF-1.4\ninvoice\n")
    expense_res = call_tool_raw("add_expense", {
      reimbursement_id: reimb_id,
      purpose: "Hotel",
      date: "2026-11-21",
      amount: 120.0,
      attachment_signed_id: invoice_signed_id
    })
    assert_not expense_res.dig("result", "isError")
    expense_id = JSON.parse(expense_res.dig("result", "content", 0, "text")).dig("expense", "id")

    invalid_check = call_tool("validate_reimbursement", { reimbursement_id: reimb_id })
    assert_equal false, invalid_check["valid"]
    assert invalid_check["errors"].any? { |e| e["field"] == "bank_receipt_attachment" || e["message"].include?("TUIR") }

    receipt_signed_id = direct_upload!(
      filename: "contabile.pdf",
      content_type: "application/pdf",
      bytes: "%PDF-1.4\nbank-receipt\n",
      purpose: "bank_receipt"
    )
    updated = call_tool("update_expense", {
      reimbursement_id: reimb_id,
      expense_id: expense_id,
      bank_receipt_signed_id: receipt_signed_id
    })
    assert_equal "contabile.pdf", updated.dig("expense", "bank_receipt_attachment", "filename")

    valid_check = call_tool("validate_reimbursement", { reimbursement_id: reimb_id })
    assert_equal true, valid_check["valid"]
  end

  test "car expenses calculate amount server-side and can be updated or deleted" do
    draft = call_tool("create_reimbursement_draft", {
      fund_id: @fund.id,
      project: "Trasferta auto",
      role: "volunteer"
    })
    reimb_id = draft.dig("reimbursement", "id")

    car_res = call_tool("add_car_expense", {
      reimbursement_id: reimb_id,
      purpose: "Bari - Lecce",
      date: "2026-11-15",
      vehicle_id: @vehicle.id,
      calculation_date: "2026-11-15",
      departure: "Bari",
      arrival: "Lecce",
      distance: 150,
      return_trip: true,
      quota_capitale: 0.20,
      carburante: 0.12,
      pneumatici: 0.03,
      manutenzione: 0.05
    })
    # (0.20 + 0.12 + 0.03 + 0.05) = 0.40 * (150 * 2) / 2 = 60.00
    assert_equal 60.0, car_res.dig("expense", "amount")
    assert_equal true, car_res.dig("expense", "car")
    expense_id = car_res.dig("expense", "id")

    upd_draft = call_tool("update_reimbursement_draft", {
      reimbursement_id: reimb_id,
      project: "Trasferta auto aggiornata"
    })
    assert_equal "Trasferta auto aggiornata", upd_draft.dig("reimbursement", "project")

    del_res = call_tool("delete_expense", {
      reimbursement_id: reimb_id,
      expense_id: expense_id
    })
    assert_equal true, del_res["deleted"]
    assert_equal 0, Reimboursement.find(reimb_id).expenses.count
  end

  test "parse_electronic_invoice extracts fields from uploaded FatturaPA XML" do
    xml_invoice = <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <p:FatturaElettronica xmlns:p="http://ivaservizi.agenziaentrate.gov.it/docs/xsd/fatture/v1.2">
        <FatturaElettronicaHeader>
          <CedentePrestatore>
            <DatiAnagrafici>
              <IdFiscaleIVA><IdPaese>IT</IdPaese><IdCodice>01234567890</IdCodice></IdFiscaleIVA>
              <Anagrafica><Denominazione>Albergo Test SRL</Denominazione></Anagrafica>
            </DatiAnagrafici>
          </CedentePrestatore>
          <CessionarioCommittente>
            <DatiAnagrafici>
              <CodiceFiscale>94039910156</CodiceFiscale>
              <Anagrafica><Denominazione>Wikimedia Italia</Denominazione></Anagrafica>
            </DatiAnagrafici>
          </CessionarioCommittente>
        </FatturaElettronicaHeader>
        <FatturaElettronicaBody>
          <DatiGenerali>
            <DatiGeneraliDocumento>
              <Divisa>EUR</Divisa>
              <Data>2026-11-18</Data>
              <Numero>FT-42</Numero>
              <ImportoTotaleDocumento>145.00</ImportoTotaleDocumento>
            </DatiGeneraliDocumento>
          </DatiGenerali>
        </FatturaElettronicaBody>
      </p:FatturaElettronica>
    XML

    signed_id = direct_upload!(filename: "fattura.xml", content_type: "application/xml", bytes: xml_invoice)
    parsed = call_tool("parse_electronic_invoice", { blob_signed_id: signed_id })

    assert_equal "fattura.xml", parsed["filename"]
    assert_equal "Albergo Test SRL", parsed.dig("invoice", "supplier", "name")
    assert_equal "FT-42", parsed.dig("invoice", "general", "number")
    assert_equal "2026-11-18", parsed.dig("invoice", "general", "date")
    assert_equal 145.0, parsed.dig("invoice", "general", "total_amount")
  end

  test "enforces strict user scoping even for admin users and enforces token scopes" do
    _, admin_raw = ApiToken.generate_for!(user: @admin_user, name: "Admin Token")
    user_reimb = reimboursements(:one)

    res = call_tool_raw("get_reimbursement", { reimbursement_id: user_reimb.id }, token: admin_raw)
    assert_equal true, res.dig("result", "isError")

    _, readonly_raw = ApiToken.generate_for!(
      user: @user,
      name: "Read Only",
      scopes: [ "reimbursements:read" ]
    )
    write_denied = call_tool_raw("create_reimbursement_draft", { project: "Blocked" }, token: readonly_raw)
    assert_equal true, write_denied.dig("result", "isError")
    assert_match(/reimbursements:write/, write_denied.dig("result", "content", 0, "text"))

    _, nosubmit_raw = ApiToken.generate_for!(
      user: @user,
      name: "No Submit",
      scopes: %w[reimbursements:read reimbursements:write]
    )
    submit_denied = call_tool_raw("submit_reimbursement", { reimbursement_id: user_reimb.id, confirmed: true }, token: nosubmit_raw)
    assert_equal true, submit_denied.dig("result", "isError")
    assert_match(/reimbursements:submit/, submit_denied.dig("result", "content", 0, "text"))
  end

  private

  def json_headers
    { "CONTENT_TYPE" => "application/json", "ACCEPT" => "application/json" }
  end

  def auth_headers(token)
    json_headers.merge("Authorization" => "Bearer #{token}")
  end

  def initialize_payload
    {
      jsonrpc: "2.0",
      id: 1,
      method: "initialize",
      params: {
        protocolVersion: "2025-03-26",
        capabilities: {},
        clientInfo: { name: "minitest", version: "1.0" }
      }
    }.to_json
  end

  def mcp_rpc(method, params = {}, token: @raw_token)
    payload = { jsonrpc: "2.0", id: rand(1..10_000), method: method, params: params }.to_json
    post "/mcp", params: payload, headers: auth_headers(token)
    assert_response :success
    JSON.parse(response.body)
  end

  def call_tool_raw(name, arguments = {}, token: @raw_token)
    mcp_rpc("tools/call", { name: name, arguments: arguments }, token: token)
  end

  def call_tool(name, arguments = {}, token: @raw_token)
    rpc = call_tool_raw(name, arguments, token: token)
    assert_not rpc.dig("result", "isError"), "Tool #{name} failed unexpectedly: #{rpc}"
    JSON.parse(rpc.dig("result", "content", 0, "text"))
  end

  def direct_upload!(filename:, content_type:, bytes:, purpose: "attachment")
    checksum = Digest::MD5.base64digest(bytes)
    upload_info = call_tool("create_upload_url", {
      filename: filename,
      content_type: content_type,
      byte_size: bytes.bytesize,
      checksum: checksum,
      purpose: purpose
    })

    uri = URI.parse(upload_info["upload_url"])
    put uri.request_uri,
        params: bytes,
        headers: upload_info["headers"].merge("Content-Length" => bytes.bytesize.to_s)
    assert_response :no_content

    upload_info["signed_id"]
  end
end
