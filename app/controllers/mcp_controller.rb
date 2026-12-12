class McpController < ActionController::API
  before_action :authenticate_api_token!
  before_action :set_locale, only: [ :handle ]
  around_action :with_active_storage_url_options, only: [ :handle ]

  # Prevent Rails parameter parser from parsing JSON-RPC payloads (including malformed JSON or batches),
  # since #handle reads request.raw_post directly and returns proper JSON-RPC 2.0 errors.
  def dispatch(name, req, res)
    req.set_header("action_dispatch.request.request_parameters", {})
    super
  end

  def handle
    body = request.raw_post.to_s
    if body.blank?
      return render_jsonrpc_error(-32700, "Parse error: empty request body", status: :bad_request)
    end

    begin
      JSON.parse(body)
    rescue JSON::ParserError
      return render_jsonrpc_error(-32700, "Parse error: invalid JSON", status: :bad_request)
    end

    server = RimborsiMcp::ServerFactory.build(
      server_context: {
        user: @current_user,
        api_token: @current_api_token,
        base_url: request.base_url
      }
    )

    result = server.handle_json(body)
    if result.blank?
      head :accepted
    else
      render body: result, content_type: "application/json", status: :ok
    end
  end

  def method_not_allowed
    head :method_not_allowed
  end

  private

  def authenticate_api_token!
    user = request.env["warden"]&.authenticate(:api_token, scope: :user, store: false)
    unless user
      response.headers["WWW-Authenticate"] = 'Bearer realm="Rimborsi MCP"'
      render json: { error: "Unauthorized" }, status: :unauthorized
      return
    end

    @current_user = user
    @current_api_token = request.env["rimborsi.api_token"]
  end

  def set_locale
    loc = @current_user&.locale.to_s.to_sym
    I18n.locale = I18n.available_locales.include?(loc) ? loc : I18n.default_locale
  end

  def with_active_storage_url_options
    ActiveStorage::Current.set(
      url_options: {
        protocol: request.protocol,
        host: request.host,
        port: request.optional_port
      }
    ) do
      yield
    end
  end

  def render_jsonrpc_error(code, message, status:)
    render json: {
      jsonrpc: "2.0",
      id: nil,
      error: {
        code: code,
        message: message
      }
    }, status: status
  end
end
