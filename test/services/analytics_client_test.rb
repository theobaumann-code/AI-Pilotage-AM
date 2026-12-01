require "test_helper"

# Reads Analytics through its internal integration route, with the service token and the reader's SideCare email.
class AnalyticsClientTest < ActiveSupport::TestCase
  def client(body, email: "theo@sidecare.com", token: "x" * 40, requests: [])
    transport = ->(request) { requests << request; body.is_a?(Proc) ? body.call : JSON.generate(body) }
    AnalyticsClient.new(email: email, base_url: "https://analytics.test", token: token,
                        cache: ActiveSupport::Cache::MemoryStore.new, transport: transport)
  end

  def rollup
    { "sales" => [], "rollup" => { "bySales" => [], "byContract" => [] } }
  end

  test "asks for the ARR rollup of the year with the token and the reader" do
    requests = []
    reader = client(rollup, requests: requests)
    assert_equal rollup, reader.arr_stats(2026)
    reader.arr_stats(2026)
    assert_equal 1, requests.size, "cached for the year"
    request = requests.first
    assert_equal "/api/integrations/salesoutbound/analytics/admin-stats", request.uri.path
    assert_equal({ "view" => "arr", "year" => "2026" }, URI.decode_www_form(request.uri.query).to_h)
    assert_equal "Bearer #{"x" * 40}", request["Authorization"]
    assert_equal "theo@sidecare.com", request["x-salesoutbound-user"]

    reader.arr_stats(2026, force: true)
    assert_equal 2, requests.size
  end

  test "refuses an unexpected answer, an Analytics error, a missing token or a foreign email" do
    assert_raises(AnalyticsClient::Error) { client({ "rollup" => {} }).arr_stats(2026) }
    error = assert_raises(AnalyticsClient::Error) { client({ "error" => "Vue invalide." }).arr_stats(2026) }
    assert_includes error.message, "Vue invalide."
    assert_raises(AnalyticsClient::Error) { client(-> { "<html>" }).arr_stats(2026) }
    assert_raises(AnalyticsClient::Error) { client(rollup, token: "").arr_stats(2026) }
    assert_raises(AnalyticsClient::Error) { client(rollup, email: "someone@example.com").arr_stats(2026) }
  end

  test "reads the health TSA rate of Analytics' settings" do
    assert_in_delta 0.1532, client({ "healthTsaRate" => 0.1532 }).health_tsa_rate, 1e-9
  end
end
