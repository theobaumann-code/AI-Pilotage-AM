require "test_helper"

class SidecareMcpClientTest < ActiveSupport::TestCase
  FakeConnection = Struct.new(:tokens) do
    def access_token(rejected_token: nil)
      rejected_token ? tokens.last : tokens.first
    end
  end

  setup do
    SidecareMcpClient.pause_store = ActiveSupport::Cache::MemoryStore.new
  end

  teardown do
    SidecareMcpClient.pause_store = nil
  end

  def http_status(klass, code, retry_after: nil)
    response = klass.new("1.1", code, "x")
    response["Retry-After"] = retry_after if retry_after
    response.instance_variable_set(:@read, true)
    response.body = ""
    response
  end

  test "a BO 503 or 429 pauses every reader, honouring Retry-After up to an hour" do
    freeze_time do
      assert_raises(SidecareMcpClient::Error) { SidecareMcpClient.check!(http_status(Net::HTTPServiceUnavailable, "503")) }
      assert_equal Time.current.to_i + 15.minutes.to_i, SidecareMcpClient.paused_until
      calls = 0
      http = ->(_request) { calls += 1 }
      error = assert_raises(SidecareMcpClient::Error) do
        SidecareMcpClient.new(connection: FakeConnection.new([ "token" ]), transport: http).terminations(from: Date.current, through: Date.current)
      end
      assert_match "en pause", error.message
      assert_equal 0, calls
      SidecareMcpClient.resume!
      assert_raises(SidecareMcpClient::Error) { SidecareMcpClient.check!(http_status(Net::HTTPTooManyRequests, "429", retry_after: "86400")) }
      assert_equal Time.current.to_i + 1.hour.to_i, SidecareMcpClient.paused_until
      SidecareMcpClient.resume!
      assert_raises(SidecareMcpClient::Error) { SidecareMcpClient.check!(http_status(Net::HTTPBadRequest, "400")) }
      assert_nil SidecareMcpClient.paused_until, "a tool or request error is not an overload"
    end
  end

  test "the BO is read on weekdays from 9:00 to 18:00 in Paris" do
    assert SidecareMcpClient.live_window?(Time.utc(2026, 11, 10, 8, 0))
    assert_not SidecareMcpClient.live_window?(Time.utc(2026, 11, 10, 7, 59))
    assert_not SidecareMcpClient.live_window?(Time.utc(2026, 11, 10, 17, 0))
    assert_not SidecareMcpClient.live_window?(Time.utc(2026, 11, 14, 10, 0))
    assert SidecareMcpClient.live_window?(Time.utc(2026, 7, 1, 15, 30))
    assert_not SidecareMcpClient.live_window?(Time.utc(2026, 7, 1, 16, 0))
  end

  def rpc_response(request, result, sse: false)
    body = JSON.generate(jsonrpc: "2.0", id: JSON.parse(request.body)["id"], result: result)
    response = Net::HTTPOK.new("1.1", "200", "OK")
    response["Content-Type"] = sse ? "text/event-stream" : "application/json"
    response.instance_variable_set(:@read, true)
    response.body = sse ? "event: message\ndata: #{body}\n\n" : body
    response
  end

  test "initializes once, reads every page without a status filter and accepts SSE" do
    requests = []
    http = ->(request) do
      message = JSON.parse(request.body)
      requests << message
      result = if message["method"] == "initialize"
        { protocolVersion: "2025-03-26" }
      else
        args = message.dig("params", "arguments")
        assert_equal "search_contract_terminations", message.dig("params", "name")
        assert_nil args["operation_statuses"], "changed signed and canceled letters must be returned"
        assert_equal "2025-03-26", request["MCP-Protocol-Version"]
        { structuredContent: { contract_terminations: [ { id: args["offset"] + 1 } ],
          pagination: { has_more: args["offset"].zero?, next_offset: 50 } } }
      end
      rpc_response(request, result, sse: true)
    end
    client = SidecareMcpClient.new(connection: FakeConnection.new([ "token" ]), transport: http)
    assert_equal [ { "id" => 1 }, { "id" => 51 } ], client.terminations(from: Date.current - 1, through: Date.current)
    assert_equal %w[initialize tools/call tools/call], requests.map { |request| request["method"] }
  end

  test "a rejected token is refreshed once and the session is reinitialized" do
    rejected = false
    http = ->(request) do
      if request["Authorization"] == "Bearer old"
        rejected = true
        raise SidecareMcpClient::Error, "Connexion MCP SideCare refusée (HTTP 401)."
      end
      message = JSON.parse(request.body)
      rpc_response(request, message["method"] == "initialize" ? { protocolVersion: "2025-03-26" } :
        { structuredContent: { contract_terminations: [], pagination: { has_more: false } } })
    end
    assert_empty SidecareMcpClient.new(connection: FakeConnection.new(%w[old new]), transport: http).terminations(from: Date.current, through: Date.current)
    assert rejected
  end

  test "rejects a stalled pagination without returning partial data" do
    http = ->(request) do
      message = JSON.parse(request.body)
      rpc_response(request, message["method"] == "initialize" ? { protocolVersion: "2025-03-26" } :
        { structuredContent: { contract_terminations: [], pagination: { has_more: true, next_offset: 0 } } })
    end
    assert_raises(SidecareMcpClient::Error) do
      SidecareMcpClient.new(connection: FakeConnection.new([ "token" ]), transport: http).terminations(from: Date.current, through: Date.current)
    end
  end

  test "rejects ranges longer than the BO limit" do
    assert_raises(SidecareMcpClient::Error) do
      SidecareMcpClient.new(connection: FakeConnection.new([ "token" ])).terminations(from: Date.current - 92, through: Date.current)
    end
  end

  test "malformed MCP content fails explicitly" do
    [ { structuredContent: [] }, { content: "bad" }, { content: [ nil, { type: "text", text: "invalid-json" } ] } ].each do |result|
      http = ->(request) do
        message = JSON.parse(request.body)
        rpc_response(request, message["method"] == "initialize" ? { protocolVersion: "2025-03-26" } : result)
      end
      assert_raises(SidecareMcpClient::Error) do
        SidecareMcpClient.new(connection: FakeConnection.new([ "token" ]), transport: http).terminations(from: Date.current, through: Date.current)
      end
    end
  end
end
