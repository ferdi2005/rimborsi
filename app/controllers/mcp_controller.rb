class McpController < ActionController::API
  before_action :validate_origin!
  before_action :authenticate_api_token!
  before_action :enforce_token_rate_limit!
  before_action :set_locale, only: [ :handle ]
  around_action :with_active_storage_url_options, only: [ :handle ]

  # Prevent Rails parameter parser from parsing JSON-RPC payloads (including malformed JSON or batches),
  # since #handle reads request.raw_post directly and returns proper JSON-RPC 2.0 errors.
  def dispatch(name, req, res)
    req.set_header("action_dispatch.request.request_parameters", {})
    super
  end

  def handle
    server = RimborsiMcp::ServerFactory.build(
      server_context: {
        user: @current_user,
        api_token: @current_api_token,
        base_url: request.base_url
      }
    )

    result = server.handle_json(request.raw_post.to_s)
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

  def validate_origin!
    origin = request.headers["Origin"].to_s.strip
    return if origin.blank?

    allowed_origins = [ request.base_url ] + ENV.fetch("MCP_ALLOWED_ORIGINS", "").split(",").map(&:strip).reject(&:blank?)
    return if allowed_origins.include?(origin)

    render json: { error: "Forbidden origin" }, status: :forbidden
  end

  def enforce_token_rate_limit!
    return unless @current_api_token

    allowed, retry_after = RimborsiMcp::RateLimiter.check!(
      key: "token:#{@current_api_token.id}",
      limit: RimborsiMcp::RateLimiter::TOKEN_LIMIT,
      period: RimborsiMcp::RateLimiter::WINDOW_SECONDS
    )
    return if allowed

    response.headers["Retry-After"] = retry_after.to_s
    render json: { error: "Rate limit exceeded" }, status: :too_many_requests
  end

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
end
