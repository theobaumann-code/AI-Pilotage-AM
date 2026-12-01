# One dedicated, read-only OAuth grant. Tokens stay encrypted in PostgreSQL and never reach the browser.
class SidecareMcpConnection < ApplicationRecord
  def self.current
    find_by(name: "sidecare")
  end

  def credential
    encryptor.decrypt_and_verify(credential_ciphertext)
  rescue ActiveSupport::MessageEncryptor::InvalidMessage
    raise SidecareMcpClient::Error, "Connexion MCP SideCare à renouveler."
  end

  def store_token!(body, client_id:)
    scopes = body["scope"].to_s.split
    unless body["access_token"].is_a?(String) && body["access_token"].present? &&
        body["refresh_token"].is_a?(String) && body["refresh_token"].present? &&
        body["token_type"].to_s.downcase == "bearer" && body["expires_in"].is_a?(Numeric) && body["expires_in"] > 60 &&
        scopes.include?("mcp:read") && !scopes.include?("mcp:write")
      raise SidecareMcpClient::Error, "Autorisation MCP invalide : une connexion en lecture seule est requise."
    end
    data = { "client_id" => client_id, "access_token" => body["access_token"], "refresh_token" => body["refresh_token"],
      "expires_at" => Time.current.to_i + body["expires_in"] }
    update!(credential_ciphertext: encryptor.encrypt_and_sign(data))
  end

  # Refresh tokens rotate once. The database row lock serializes refreshes across web processes.
  def access_token(rejected_token: nil, oauth_client: SidecareMcpClient)
    with_lock do
      data = credential
      if data.fetch("expires_at") <= Time.current.to_i + 60 || data.fetch("access_token") == rejected_token
        SidecareMcpClient.ensure_not_paused!
        begin
          token = oauth_client.oauth("/oauth/token", grant_type: "refresh_token", client_id: data.fetch("client_id"),
            refresh_token: data.fetch("refresh_token"), resource: SidecareMcpClient::RESOURCE)
        rescue SidecareMcpClient::Error => error
          # A revoked grant needs a reconnection: retrying sooner cannot succeed.
          SidecareMcpClient.pause!(SidecareMcpClient::MAX_PAUSE, "renouvellement OAuth refusé") if error.message.match?(/HTTP 4(?!29)\d\d/)
          raise
        end
        store_token!(token, client_id: data.fetch("client_id"))
        data = credential
      end
      data.fetch("access_token")
    end
  end

  private

  def encryptor
    key = Rails.application.key_generator.generate_key("pilotage-am-sidecare-mcp-v1", 32)
    ActiveSupport::MessageEncryptor.new(key, cipher: "aes-256-gcm", serializer: JSON)
  end
end
