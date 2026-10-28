require "test_helper"

class SidecareMcpConnectionTest < ActiveSupport::TestCase
  FakeOAuth = Struct.new(:handler) do
    def oauth(path, **arguments)
      handler.call(path, **arguments)
    end
  end
  def token(**attributes)
    { "access_token" => "access-sensitive", "refresh_token" => "refresh-sensitive", "token_type" => "Bearer",
      "scope" => "mcp:read", "expires_in" => 3600 }.merge(attributes.stringify_keys)
  end

  test "credentials are encrypted at rest and refreshed with the rotated token" do
    connection = SidecareMcpConnection.new(name: "sidecare")
    connection.store_token!(token(expires_in: 61), client_id: "client")
    assert_not_includes connection.reload.credential_ciphertext, "sensitive"
    assert_equal "access-sensitive", connection.access_token
    travel 2.minutes do
      oauth = FakeOAuth.new(->(path, **args) do
        assert_equal "/oauth/token", path
        assert_equal "refresh-sensitive", args[:refresh_token]
        token(access_token: "next-access", refresh_token: "next-refresh")
      end)
      assert_equal "next-access", connection.access_token(oauth_client: oauth)
    end
    assert_equal "next-refresh", connection.reload.credential["refresh_token"]
  end

  test "write scopes and incomplete OAuth grants are never persisted" do
    connection = SidecareMcpConnection.new(name: "sidecare")
    [ token(scope: "mcp:read mcp:write"), token(scope: "other"), token(refresh_token: nil) ].each do |body|
      assert_raises(SidecareMcpClient::Error) { connection.store_token!(body, client_id: "client") }
    end
    assert_not connection.persisted?
  end
end
