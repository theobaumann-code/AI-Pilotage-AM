require "digest"

class SidecareMcpConnectionsController < ApplicationController
  before_action :require_admin!

  def create
    callback = callback_sidecare_mcp_connection_url
    registration = oauth("/oauth/register", {
      client_name: "SideCare Pilotage AM - résiliations", redirect_uris: [ callback ],
      grant_types: %w[authorization_code refresh_token], response_types: [ "code" ],
      token_endpoint_auth_method: "none", scope: "mcp:read"
    }, json: true)
    raise SidecareMcpClient::Error, "Client OAuth SideCare invalide." unless registration["client_id"].is_a?(String) && registration["client_id"].present?

    verifier = SecureRandom.urlsafe_base64(32)
    state = SecureRandom.urlsafe_base64(32)
    session[:sidecare_mcp_oauth] = { client_id: registration["client_id"], verifier: verifier, state: state,
      redirect_uri: callback, user_id: current_user.id, expires_at: 10.minutes.from_now.to_i }
    query = URI.encode_www_form(client_id: registration["client_id"], redirect_uri: callback, response_type: "code",
      scope: "mcp:read", resource: SidecareMcpClient::RESOURCE, state: state,
      code_challenge: Base64.urlsafe_encode64(Digest::SHA256.digest(verifier), padding: false), code_challenge_method: "S256")
    redirect_to "#{SidecareMcpClient::ORIGIN}/oauth/authorize?#{query}", allow_other_host: true, status: :see_other
  rescue SidecareMcpClient::Error => error
    message = if error.message.include?("HTTP 422")
      "Le BO SideCare doit autoriser l'adresse de retour de Pilotage AM. Utilisez la connexion depuis le poste administrateur."
    else
      error.message
    end
    redirect_to resiliations_en_attente_path, alert: message
  end

  def callback
    pending = session.delete(:sidecare_mcp_oauth)&.with_indifferent_access
    unless pending && pending[:user_id] == current_user.id && pending[:expires_at].to_i > Time.current.to_i &&
        params[:state].present? && ActiveSupport::SecurityUtils.secure_compare(pending[:state], params[:state].to_s)
      redirect_to resiliations_en_attente_path, alert: "Autorisation SideCare expirée ou invalide."
      return
    end
    raise SidecareMcpClient::Error, "Autorisation SideCare refusée." if params[:error].present? || params[:code].blank?

    token = oauth("/oauth/token", grant_type: "authorization_code", client_id: pending[:client_id],
      code: params[:code].to_s, redirect_uri: pending[:redirect_uri], code_verifier: pending[:verifier], resource: SidecareMcpClient::RESOURCE)
    connection = SidecareMcpConnection.current || SidecareMcpConnection.new(name: "sidecare")
    connection.store_token!(token, client_id: pending[:client_id])
    SidecareMcpClient.resume!
    redirect_to resiliations_en_attente_path, notice: "MCP SideCare connecté en lecture seule."
  rescue SidecareMcpClient::Error => error
    redirect_to resiliations_en_attente_path, alert: error.message
  end

  def destroy
    SidecareMcpConnection.current&.destroy!
    redirect_to resiliations_en_attente_path, notice: "Connexion MCP SideCare retirée de Pilotage AM."
  end

  private

  def oauth(path, attributes = {}, **options)
    SidecareMcpClient.oauth(path, attributes, **options)
  end
end
