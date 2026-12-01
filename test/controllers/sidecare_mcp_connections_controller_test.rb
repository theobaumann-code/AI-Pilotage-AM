require "test_helper"

class SidecareMcpConnectionsControllerTest < ActionController::TestCase
  include Devise::Test::ControllerHelpers

  setup do
    @admin = User.create!(email: "mcp-admin@example.com", name: "Admin MCP", active: true, admin: true)
    sign_in @admin
    @oauth_calls = []
    calls = @oauth_calls
    @controller.define_singleton_method(:oauth) do |path, attributes = {}, **options|
      calls << [ path, attributes.merge(options) ]
      if path == "/oauth/register"
        { "client_id" => "dedicated-client" }
      else
        { "access_token" => "private-access", "refresh_token" => "private-refresh", "expires_in" => 3600,
          "token_type" => "Bearer", "scope" => "mcp:read" }
      end
    end
  end

  test "connects through read-only OAuth with state, PKCE and encrypted credentials" do
    post :create
    assert_response :see_other
    authorization = URI(response.location)
    assert_equal "www.sidecare.com", authorization.host
    query = URI.decode_www_form(authorization.query).to_h
    assert_equal "mcp:read", query["scope"]
    assert_equal "S256", query["code_challenge_method"]
    pending = session[:sidecare_mcp_oauth].with_indifferent_access
    assert_equal Base64.urlsafe_encode64(Digest::SHA256.digest(pending[:verifier]), padding: false), query["code_challenge"]
    assert_equal "mcp:read", @oauth_calls.first.last[:scope]

    get :callback, params: { code: "authorization-code", state: query["state"] }
    assert_redirected_to resiliations_en_attente_path
    assert_equal "private-access", SidecareMcpConnection.current.credential["access_token"]
    assert_not_includes SidecareMcpConnection.current.credential_ciphertext, "private"
    assert_nil session[:sidecare_mcp_oauth]
    assert_equal pending[:verifier], @oauth_calls.last.last[:code_verifier]
  end

  test "rejects invalid state, expired grants and callback replay" do
    post :create
    pending = session[:sidecare_mcp_oauth].with_indifferent_access
    get :callback, params: { code: "code", state: "wrong-state" }
    assert_nil SidecareMcpConnection.current
    assert_equal 1, @oauth_calls.size

    get :callback, params: { code: "code", state: pending[:state] }
    assert_nil SidecareMcpConnection.current
    post :create
    pending = session[:sidecare_mcp_oauth].with_indifferent_access
    travel 11.minutes do
      get :callback, params: { code: "code", state: pending[:state] }
      assert_nil SidecareMcpConnection.current
    end
    assert_equal 2, @oauth_calls.size
  end

  test "only real administrators may connect, receive callbacks or disconnect" do
    sign_out @admin
    sign_in User.create!(email: "mcp-kam@example.com", name: "KAM MCP", active: true, role: "KAM")
    post :create
    assert_redirected_to root_path
    get :callback, params: { code: "code", state: "state" }
    assert_redirected_to root_path
    delete :destroy
    assert_redirected_to root_path
    assert_empty @oauth_calls
  end

  test "a refused HTTPS callback explains the available local connection path" do
    @controller.define_singleton_method(:oauth) do |*_args, **_options|
      raise SidecareMcpClient::Error, "Connexion MCP SideCare refusée (HTTP 422)."
    end
    post :create
    assert_redirected_to resiliations_en_attente_path
    assert_match "poste administrateur", flash[:alert]
    assert_nil session[:sidecare_mcp_oauth]
  end
end
