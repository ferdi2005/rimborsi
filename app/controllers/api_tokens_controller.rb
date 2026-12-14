class ApiTokensController < ApplicationController
  EXPIRY_OPTIONS = {
    "30" => 30,
    "90" => 90,
    "365" => 365
  }.freeze

  def index
    load_index_state
    response.headers["Cache-Control"] = "no-store" if @created_token.present?
  end

  def create
    token_params = params.fetch(:api_token, {}).permit(:name, :expires_in_days, scopes: [])
    selected_scopes = Array(token_params[:scopes]).reject(&:blank?)
    expires_at = resolve_expires_at(token_params[:expires_in_days])

    record, raw_token = ApiToken.generate_for!(
      user: current_user,
      name: token_params[:name],
      scopes: selected_scopes,
      expires_at: expires_at
    )

    flash[:created_api_token] = raw_token
    redirect_to api_tokens_path, notice: t("controllers.api_tokens.create_success", name: record.name)
  rescue ActiveRecord::RecordInvalid => e
    @api_token = e.record
    load_index_state
    render :index, status: :unprocessable_entity
  end

  def destroy
    token = current_user.api_tokens.find(params[:id])
    token.revoke!
    redirect_to api_tokens_path, notice: t("controllers.api_tokens.revoke_success", name: token.name)
  end

  private

  def load_index_state
    @api_tokens = current_user.api_tokens.order(created_at: :desc)
    @created_token = flash[:created_api_token]
    @api_token ||= current_user.api_tokens.build(scopes: ApiToken::ALL_SCOPES.join(" "))
  end

  def resolve_expires_at(days_param)
    days = EXPIRY_OPTIONS[days_param.to_s]
    days ? days.days.from_now : nil
  end
end
