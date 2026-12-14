require "test_helper"
require "digest"
require "base64"
require "uri"

class McpControllerTest < ActionDispatch::IntegrationTest
  setup do
    RimborsiMcp::RateLimiter.reset!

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

  test "invalid or empty JSON returns JSON-RPC parse error and notifications return 202" do
    post "/mcp", params: "{not-json", headers: auth_headers(@raw_token)
    assert_response :success
    parsed = JSON.parse(response.body)
    assert_equal(-32700, parsed.dig("error", "code"))

    post "/mcp", params: "", headers: auth_headers(@raw_token)
    assert_response :success
    parsed_empty = JSON.parse(response.body)
    assert_equal(-32700, parsed_empty.dig("error", "code"))

    notification = { jsonrpc: "2.0", method: "notifications/initialized" }.to_json
    post "/mcp", params: notification, headers: auth_headers(@raw_token)
    assert_response :accepted
  end

  test "tools/list and prompts/get expose expected schema without deprecated fields" do
    post "/mcp", params: initialize_payload, headers: auth_headers(@raw_token)
    assert_response :success
    init_res = JSON.parse(response.body)
    assert_match(/Do not include invoice, receipt, or document numbers/, init_res.dig("result", "instructions"))
    assert_match(/drafts only/, init_res.dig("result", "instructions"))

    tools_res = mcp_rpc("tools/list")
    tools = tools_res.dig("result", "tools")
    tool_names = tools.map { |t| t["name"] }

    assert_equal 16, tool_names.size
    assert_not_includes tool_names, "preview_car_expense"
    assert_not_includes tool_names, "submit_reimbursement"
    %w[add_note create_bank_account create_vehicle].each do |new_tool|
      assert_includes tool_names, new_tool
    end

    %w[add_expense add_car_expense update_expense].each do |expense_tool|
      tool = tools.find { |t| t["name"] == expense_tool }
      props = tool.dig("inputSchema", "properties").keys
      assert_not_includes props, "fund_id", "#{expense_tool} must not expose fund_id"
      assert_not_includes props, "project", "#{expense_tool} must not expose project"
    end

    %w[add_expense update_expense].each do |tool_name|
      tool = tools.find { |t| t["name"] == tool_name }
      assert_match(/Do NOT include invoice\/receipt numbers/, tool.dig("inputSchema", "properties", "purpose", "description"))
    end

    prompts_res = mcp_rpc("prompts/list")
    prompt_names = prompts_res.dig("result", "prompts").map { |p| p["name"] }
    assert_includes prompt_names, "create_reimbursement_from_documents"

    prompt_get = mcp_rpc("prompts/get", { name: "create_reimbursement_from_documents", arguments: { notes: "~/viaggio" } })
    prompt_text = prompt_get.dig("result", "messages", 0, "content", "text")
    assert_includes prompt_text, "SPID"
    assert_includes prompt_text, "ACI"
    assert_includes prompt_text, "~/viaggio"
    assert_includes prompt_text, "never append invoice or receipt numbers"
    assert_includes prompt_text, "--data-binary"
    assert_includes prompt_text, "create_bank_account"
    assert_includes prompt_text, "create_vehicle"
    assert_includes prompt_text, "add_note"
  end

  test "full end-to-end reimbursement draft creation with direct upload, idempotency, and validation" do
    user_ctx = call_tool("get_user_context")
    assert_equal @user.email, user_ctx.dig("user", "email")
    assert_equal @bank_account.id, user_ctx["bank_accounts"].find { |b| b["default"] }["id"]
    assert user_ctx["allowed_vehicle_categories"].any?
    assert user_ctx["allowed_fuel_types"].any?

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
      initial_note: "Creato via MCP",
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
    assert_match(%r{/reimbursement/#{reimb_id}\z}, validation.dig("summary", "url"))

    fetched = call_tool("get_reimbursement", { reimbursement_id: reimb_id })
    assert_equal 1, fetched.dig("reimbursement", "expenses").size

    listed = call_tool("list_reimbursements", { statuses: [ "draft" ] })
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

    note_denied = call_tool_raw("add_note", { reimbursement_id: user_reimb.id, text: "Test" }, token: readonly_raw)
    assert_equal true, note_denied.dig("result", "isError")
    assert_match(/reimbursements:write/, note_denied.dig("result", "content", 0, "text"))
  end

  test "enforces role_other restrictions and clears role_other when switching to standard role" do
    bad_draft = call_tool_raw("create_reimbursement_draft", {
      fund_id: @fund.id,
      project: "Test ruolo",
      role: "volunteer",
      role_other: "Non dovrebbe esserci"
    })
    assert_equal true, bad_draft.dig("result", "isError")
    assert_match(/role_other/, bad_draft.dig("result", "content", 0, "text"))

    draft = call_tool("create_reimbursement_draft", {
      fund_id: @fund.id,
      project: "Test ruolo",
      role: "other",
      role_other: "Associazione Partner"
    })
    reimb_id = draft.dig("reimbursement", "id")
    assert_equal "Associazione Partner", draft.dig("reimbursement", "role_other")

    updated = call_tool("update_reimbursement_draft", {
      reimbursement_id: reimb_id,
      role: "volunteer"
    })
    assert_equal "volunteer", updated.dig("reimbursement", "role")
    assert_nil updated.dig("reimbursement", "role_other")

    bad_update = call_tool_raw("update_reimbursement_draft", {
      reimbursement_id: reimb_id,
      role_other: "Forzatura"
    })
    assert_equal true, bad_update.dig("result", "isError")
  end

  test "prevents deleting last expense of non-draft reimbursement and enforces car vs non-car params on update_expense" do
    draft = call_tool("create_reimbursement_draft", {
      fund_id: @fund.id,
      project: "Test vincoli spesa",
      role: "volunteer"
    })
    reimb_id = draft.dig("reimbursement", "id")

    signed_id = direct_upload!(filename: "spesa.pdf", content_type: "application/pdf", bytes: "%PDF-1.4\nspesa\n")
    std_exp = call_tool("add_expense", {
      reimbursement_id: reimb_id,
      purpose: "Treno",
      date: "2026-11-20",
      amount: 40.0,
      attachment_signed_id: signed_id
    })
    std_id = std_exp.dig("expense", "id")

    # Non-car expense rejects car-only fields on update_expense
    mixed_non_car = call_tool_raw("update_expense", {
      reimbursement_id: reimb_id,
      expense_id: std_id,
      distance: 100
    })
    assert_equal true, mixed_non_car.dig("result", "isError")
    assert_match(/non-car expense/, mixed_non_car.dig("result", "content", 0, "text"))

    car_exp = call_tool("add_car_expense", {
      reimbursement_id: reimb_id,
      purpose: "Auto",
      date: "2026-11-20",
      vehicle_id: @vehicle.id,
      calculation_date: "2026-11-20",
      departure: "Bari",
      arrival: "Taranto",
      distance: 100,
      return_trip: false,
      quota_capitale: 0.2,
      carburante: 0.1,
      pneumatici: 0.05,
      manutenzione: 0.05
    })
    car_id = car_exp.dig("expense", "id")

    # Car expense rejects non-car-only fields on update_expense
    mixed_car = call_tool_raw("update_expense", {
      reimbursement_id: reimb_id,
      expense_id: car_id,
      amount: 999.0
    })
    assert_equal true, mixed_car.dig("result", "isError")
    assert_match(/car expense/, mixed_car.dig("result", "content", 0, "text"))

    Reimboursement.find(reimb_id).update_column(:status, Reimboursement.statuses[:created])

    # Can delete one of two expenses in created status, but cannot delete the last remaining one
    call_tool("delete_expense", { reimbursement_id: reimb_id, expense_id: car_id })
    last_del = call_tool_raw("delete_expense", { reimbursement_id: reimb_id, expense_id: std_id })
    assert_equal true, last_del.dig("result", "isError")
    assert_match(/last expense/, last_del.dig("result", "content", 0, "text"))
  end

  test "enforces requested_amount <= amount in drafts, rejects zero car rates, and binds uploaded blobs to creator" do
    draft = call_tool("create_reimbursement_draft", {
      fund_id: @fund.id,
      project: "Test importi e blob",
      role: "volunteer"
    })
    reimb_id = draft.dig("reimbursement", "id")

    bad_filename = call_tool_raw("create_upload_url", {
      filename: "../evil.pdf",
      content_type: "application/pdf",
      byte_size: 100,
      checksum: Digest::MD5.base64digest("x" * 100)
    })
    assert_equal true, bad_filename.dig("result", "isError")

    signed_id = direct_upload!(filename: "doc.pdf", content_type: "application/pdf", bytes: "%PDF-1.4\ndoc\n")

    over_requested = call_tool_raw("add_expense", {
      reimbursement_id: reimb_id,
      purpose: "Importo forzato",
      date: "2026-11-20",
      amount: 25.0,
      requested_amount: 50.0,
      attachment_signed_id: signed_id
    })
    assert_equal true, over_requested.dig("result", "isError")
    assert_match(/cannot exceed/, over_requested.dig("result", "content", 0, "text"))

    zero_car = call_tool_raw("add_car_expense", {
      reimbursement_id: reimb_id,
      purpose: "Auto zero",
      date: "2026-11-20",
      vehicle_id: @vehicle.id,
      calculation_date: "2026-11-20",
      departure: "Bari",
      arrival: "Trani",
      distance: 50,
      return_trip: false,
      quota_capitale: 0,
      carburante: 0,
      pneumatici: 0,
      manutenzione: 0
    })
    assert_equal true, zero_car.dig("result", "isError")

    over_car = call_tool_raw("add_car_expense", {
      reimbursement_id: reimb_id,
      purpose: "Auto over",
      date: "2026-11-20",
      vehicle_id: @vehicle.id,
      calculation_date: "2026-11-20",
      departure: "Bari",
      arrival: "Trani",
      distance: 100,
      return_trip: false,
      quota_capitale: 0.2,
      carburante: 0.1,
      pneumatici: 0.05,
      manutenzione: 0.05,
      requested_amount: 50.0
    })
    assert_equal true, over_car.dig("result", "isError")
    assert_match(/cannot exceed/, over_car.dig("result", "content", 0, "text"))

    # Blob created by user1 cannot be attached or parsed by user2
    xml_signed_id = direct_upload!(filename: "fattura_privata.xml", content_type: "application/xml", bytes: "<FatturaElettronica/>")
    _, other_raw = ApiToken.generate_for!(user: @admin_user, name: "Other User Token")
    other_draft = call_tool("create_reimbursement_draft", {
      fund_id: @fund.id,
      project: "Altro utente",
      role: "volunteer"
    }, token: other_raw)

    hijack_attach = call_tool_raw("add_expense", {
      reimbursement_id: other_draft.dig("reimbursement", "id"),
      purpose: "Hijack blob",
      date: "2026-11-20",
      amount: 10.0,
      attachment_signed_id: signed_id
    }, token: other_raw)
    assert_equal true, hijack_attach.dig("result", "isError")
    assert_match(/do not have access/, hijack_attach.dig("result", "content", 0, "text"))

    hijack_parse = call_tool_raw("parse_electronic_invoice", {
      blob_signed_id: xml_signed_id
    }, token: other_raw)
    assert_equal true, hijack_parse.dig("result", "isError")
    assert_match(/do not have access/, hijack_parse.dig("result", "content", 0, "text"))

    # Upper bounds from Expense model are enforced via MCP schema
    excessive_amount = call_tool_raw("add_expense", {
      reimbursement_id: reimb_id,
      purpose: "Importo fuori scala",
      date: "2026-11-20",
      amount: Expense::MAX_AMOUNT + 1,
      attachment_signed_id: signed_id
    })
    assert_equal true, excessive_amount.dig("result", "isError")

    excessive_car_rate = call_tool_raw("add_car_expense", {
      reimbursement_id: reimb_id,
      purpose: "Tariffa fuori scala",
      date: "2026-11-20",
      vehicle_id: @vehicle.id,
      calculation_date: "2026-11-20",
      departure: "Bari",
      arrival: "Taranto",
      distance: 100,
      return_trip: false,
      quota_capitale: Expense::MAX_CAR_RATE_PER_KM + 1,
      carburante: 0.1,
      pneumatici: 0.05,
      manutenzione: 0.05
    })
    assert_equal true, excessive_car_rate.dig("result", "isError")
  end

  test "HTTP security rejects untrusted Origin and enforces per-token rate limit" do
    post "/mcp", params: initialize_payload, headers: auth_headers(@raw_token).merge("Origin" => "https://evil.example.com")
    assert_response :forbidden

    post "/mcp", params: initialize_payload, headers: auth_headers(@raw_token).merge("Origin" => "http://www.example.com")
    assert_response :success

    RimborsiMcp::RateLimiter.reset!
    RimborsiMcp::RateLimiter::TOKEN_LIMIT.times do
      allowed, = RimborsiMcp::RateLimiter.check!(key: "token:#{@token.id}", limit: RimborsiMcp::RateLimiter::TOKEN_LIMIT)
      assert allowed
    end
    post "/mcp", params: initialize_payload, headers: auth_headers(@raw_token)
    assert_response :too_many_requests
    assert response.headers["Retry-After"].to_i >= 1

    _, other_raw = ApiToken.generate_for!(user: @user, name: "Second Token Same IP")
    post "/mcp", params: initialize_payload, headers: auth_headers(other_raw)
    assert_response :success
  end

  test "direct upload security rejects disguised HTML content and enforces pending upload quota" do
    draft = call_tool("create_reimbursement_draft", {
      fund_id: @fund.id,
      project: "Sicurezza upload",
      role: "volunteer"
    })
    reimb_id = draft.dig("reimbursement", "id")

    fake_pdf_signed_id = direct_upload!(
      filename: "evil.pdf",
      content_type: "application/pdf",
      bytes: "<!DOCTYPE html><script>alert(1)</script>"
    )
    rejected = call_tool_raw("add_expense", {
      reimbursement_id: reimb_id,
      purpose: "Finto PDF",
      date: "2026-11-20",
      amount: 10.0,
      attachment_signed_id: fake_pdf_signed_id
    })
    assert_equal true, rejected.dig("result", "isError")
    assert_match(/not allowed|does not match/, rejected.dig("result", "content", 0, "text"))

    # Fill up pending quota up to MAX_PENDING_UPLOADS_PER_USER
    existing_pending = ActiveStorage::Blob.unattached.count { |b| b.metadata["uploaded_by_user_id"].to_i == @user.id }
    (RimborsiMcp::Tools::CreateUploadUrlTool::MAX_PENDING_UPLOADS_PER_USER - existing_pending).times do |i|
      ActiveStorage::Blob.create_before_direct_upload!(
        filename: "pending_#{i}.pdf",
        byte_size: 10,
        checksum: Digest::MD5.base64digest("0123456789"),
        content_type: "application/pdf",
        metadata: { uploaded_by_user_id: @user.id }
      )
    end

    quota_err = call_tool_raw("create_upload_url", {
      filename: "over_quota.pdf",
      content_type: "application/pdf",
      byte_size: 10,
      checksum: Digest::MD5.base64digest("0123456789")
    })
    assert_equal true, quota_err.dig("result", "isError")
    assert_match(/Too many pending/, quota_err.dig("result", "content", 0, "text"))
  end

  test "idempotency rejects reusing the same key with different parameters" do
    call_tool("create_reimbursement_draft", {
      fund_id: @fund.id,
      project: "Progetto Uno",
      role: "volunteer",
      idempotency_key: "conflict-key"
    })

    conflict = call_tool_raw("create_reimbursement_draft", {
      fund_id: @fund.id,
      project: "Progetto Due",
      role: "volunteer",
      idempotency_key: "conflict-key"
    })
    assert_equal true, conflict.dig("result", "isError")
    assert_match(/different parameters/, conflict.dig("result", "content", 0, "text"))
  end

  test "onboarding tools create bank account and vehicle, and add_note works on non-draft reimbursements" do
    fresh_user = User.create!(
      email: "nuovo_utente@example.com",
      password: "password123",
      name: "Luca",
      surname: "Verdi",
      fiscal_code: "VRDLUC90A01H501X"
    )
    _, fresh_raw = ApiToken.generate_for!(user: fresh_user, name: "New User MCP")

    unconfirmed_ba = call_tool_raw("create_bank_account", {
      iban: "IT60X0542811101000000123456",
      owner: "Luca Verdi",
      confirmed: false
    }, token: fresh_raw)
    assert_equal true, unconfirmed_ba.dig("result", "isError")

    bad_iban = call_tool_raw("create_bank_account", {
      iban: "IT00INVALID",
      owner: "Luca Verdi",
      confirmed: true
    }, token: fresh_raw)
    assert_equal true, bad_iban.dig("result", "isError")

    foreign_no_bic = call_tool_raw("create_bank_account", {
      iban: "DE89370400440532013000",
      owner: "Luca Verdi",
      confirmed: true
    }, token: fresh_raw)
    assert_equal true, foreign_no_bic.dig("result", "isError")

    created_ba = call_tool("create_bank_account", {
      iban: "IT60 X054 2811 1010 0000 0123 456",
      owner: "Luca Verdi",
      bank_name: "Banca Etica",
      confirmed: true
    }, token: fresh_raw)
    assert_equal "IT60X0542811101000000123456", created_ba.dig("bank_account", "iban")
    assert_equal true, created_ba.dig("bank_account", "default")

    created_vehicle = call_tool("create_vehicle", {
      name: "Auto di Luca",
      vehicle_category: "autovettura",
      fuel_type: "ibrido_benzina",
      brand: "Toyota",
      model: "Yaris"
    }, token: fresh_raw)
    assert_equal "Toyota", created_vehicle.dig("vehicle", "brand")
    assert_equal true, created_vehicle.dig("vehicle", "default")

    draft = call_tool("create_reimbursement_draft", {
      fund_id: @fund.id,
      project: "Primo rimborso",
      role: "volunteer"
    }, token: fresh_raw)
    reimb_id = draft.dig("reimbursement", "id")

    note_on_draft = call_tool_raw("add_note", {
      reimbursement_id: reimb_id,
      text: "Nota su bozza"
    }, token: fresh_raw)
    assert_equal true, note_on_draft.dig("result", "isError")

    Reimboursement.find(reimb_id).update_column(:status, Reimboursement.statuses[:waiting])
    note_ok = call_tool("add_note", {
      reimbursement_id: reimb_id,
      text: "Ho caricato la ricevuta aggiornata",
      idempotency_key: "note-1"
    }, token: fresh_raw)
    assert_equal "Ho caricato la ricevuta aggiornata", note_ok.dig("note", "text")
  end

  test "rejects overly long strings and rescues ActiveRecord::ValueTooLong cleanly" do
    long_text = "a" * 256

    draft_res = call_tool_raw("create_reimbursement_draft", {
      fund_id: @fund.id,
      project: "Test limiti stringa",
      role: "other",
      role_other: long_text
    })
    assert_response :success
    assert_equal true, draft_res.dig("result", "isError")

    draft = call_tool("create_reimbursement_draft", {
      fund_id: @fund.id,
      project: "Test auto",
      role: "volunteer"
    })
    car_res = call_tool_raw("add_car_expense", {
      reimbursement_id: draft.dig("reimbursement", "id"),
      purpose: "Trasferta",
      date: Date.current.iso8601,
      vehicle_id: @vehicle.id,
      calculation_date: Date.current.iso8601,
      departure: long_text,
      arrival: "Milano",
      distance: 100,
      return_trip: false,
      quota_capitale: 0.1,
      carburante: 0.1,
      pneumatici: 0.05,
      manutenzione: 0.05
    })
    assert_response :success
    assert_equal true, car_res.dig("result", "isError")

    rescued = RimborsiMcp::Tools::BaseTool.handle_mcp_errors do
      raise ActiveRecord::ValueTooLong, "value too long"
    end
    assert rescued.error?
    assert_includes rescued.content.first[:text], "maximum allowed length"
  end

  test "enforces MAX_PER_USER limit on create_bank_account and create_vehicle tools" do
    fresh_user = User.create!(
      email: "limit-test-#{SecureRandom.hex(4)}@example.com",
      password: "Password123!",
      name: "Giulia",
      surname: "Bianchi",
      fiscal_code: "NROLCA90A01H501K",
      active: true,
      confirmed_at: Time.current
    )
    _, fresh_raw = ApiToken.generate_for!(user: fresh_user, name: "Limit Test Token")

    BankAccount::MAX_PER_USER.times do |i|
      res = call_tool("create_bank_account", {
        iban: "IT60X0542811101000000123456",
        owner: "Giulia Bianchi #{i}",
        confirmed: true
      }, token: fresh_raw)
      assert res.dig("bank_account", "id").present?
    end

    ba_over = call_tool_raw("create_bank_account", {
      iban: "IT60X0542811101000000123456",
      owner: "Giulia Bianchi Extra",
      confirmed: true
    }, token: fresh_raw)
    assert_response :success
    assert_equal true, ba_over.dig("result", "isError")

    Vehicle::MAX_PER_USER.times do |i|
      res = call_tool("create_vehicle", {
        name: "Auto #{i}",
        vehicle_category: "autovettura",
        fuel_type: "benzina_verde",
        brand: "Fiat",
        model: "Panda"
      }, token: fresh_raw)
      assert res.dig("vehicle", "id").present?
    end

    veh_over = call_tool_raw("create_vehicle", {
      name: "Auto Extra",
      vehicle_category: "autovettura",
      fuel_type: "benzina_verde",
      brand: "Fiat",
      model: "500"
    }, token: fresh_raw)
    assert_response :success
    assert_equal true, veh_over.dig("result", "isError")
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
