require "test_helper"

# Reads HubSpot's Sales PRO pipeline and its deals through the private app token.
class HubspotClientTest < ActiveSupport::TestCase
  PIPELINES = { "results" => [
    { "id" => "default", "label" => "Sales PME", "stages" => [] },
    { "id" => "777", "label" => "Sales PRO", "stages" => [
      { "id" => "won", "label" => "Signé", "displayOrder" => 3, "metadata" => { "isClosed" => "true", "probability" => "1.0" } },
      { "id" => "go", "label" => "Go client", "displayOrder" => 2, "metadata" => { "isClosed" => "false", "probability" => "0.8" } },
      { "id" => "lost", "label" => "Perdu", "displayOrder" => 4, "metadata" => { "isClosed" => "true", "probability" => "0.0" } },
      { "id" => "rdv", "label" => "RDV", "displayOrder" => 1, "metadata" => { "isClosed" => "false", "probability" => "0.2" } }
    ] }
  ] }.freeze

  def client(responses, requests: [], token: "pat-test")
    transport = lambda do |request|
      requests << request
      answer = responses.fetch(request.uri.path)
      answer = answer.shift if answer.is_a?(Array)
      answer.is_a?(Proc) ? answer.call : JSON.generate(answer)
    end
    HubspotClient.new(token: token, transport: transport)
  end

  test "finds the Sales PRO pipeline whatever its case, with its stages in board order" do
    pipeline = client({ "/crm/v3/pipelines/deals" => PIPELINES }).pipeline("sales  pro")
    assert_equal "777", pipeline.id
    assert_equal %w[RDV Go\ client Signé Perdu], pipeline.stages.map(&:label)
    assert_equal [ false, false, true, false ], pipeline.stages.map(&:won)
    assert_equal [ false, false, false, true ], pipeline.stages.map(&:lost?)
    assert_raises(HubspotClient::Error) { client({ "/crm/v3/pipelines/deals" => PIPELINES }).pipeline("Sales XXL") }
  end

  test "searches the open deals and the deals closed since the date, page after page" do
    requests = []
    pages = [
      { "results" => [ { "id" => "1", "properties" => { "dealname" => "Alpha", "dealstage" => "go", "hs_object_id" => "1" } } ],
        "paging" => { "next" => { "after" => "100" } } },
      { "results" => [ { "id" => "2", "properties" => { "dealname" => "Beta", "dealstage" => "won" } } ] }
    ]
    reader = client({ "/crm/v3/pipelines/deals" => PIPELINES, "/crm/v3/objects/deals/search" => pages }, requests: requests)
    deals = reader.deals(reader.pipeline("Sales PRO"), closed_since: Time.utc(2026, 8, 1))
    assert_equal [ "Alpha", "Beta" ], deals.map { |d| d["dealname"] }
    assert_equal "1", deals.first["id"]
    assert_not deals.first.key?("hs_object_id"), "only the properties asked for"

    searches = requests.select { |r| r.uri.path.end_with?("/search") }.map { |r| JSON.parse(r.body) }
    assert_equal 2, searches.size
    assert_equal "100", searches.last["after"]
    open, closed = searches.first["filterGroups"]
    assert_equal({ "propertyName" => "pipeline", "operator" => "EQ", "value" => "777" }, open["filters"].first)
    assert_equal %w[rdv go], open["filters"].last["values"]
    assert_equal %w[won lost], closed["filters"][1]["values"]
    assert_equal (Time.utc(2026, 8, 1).to_i * 1000).to_s, closed["filters"][2]["value"]
    assert_equal "Bearer pat-test", requests.first["Authorization"]
  end

  test "names the owners, and does without them or the portal when HubSpot refuses" do
    owners = { "results" => [ { "id" => 5, "firstName" => "Léa", "lastName" => "Sales" }, { "id" => 6, "email" => "x@sidecare.com" } ] }
    assert_equal({ "5" => "Léa Sales", "6" => "x@sidecare.com" }, client({ "/crm/v3/owners" => owners }).owners)
    refused = client({ "/crm/v3/owners" => -> { raise HubspotClient::Error, "403" }, "/account-info/v3/details" => -> { "<html>" } })
    assert_equal({}, refused.owners)
    assert_equal({ "x@sidecare.com" => "x@sidecare.com" }, client({ "/crm/v3/owners" => owners }).owner_emails)
    assert_equal({}, refused.owner_emails)
    assert_nil refused.portal_id
  end

  test "refuses to read without a token" do
    assert_raises(HubspotClient::Error) { client({}, token: "").pipeline("Sales PRO") }
  end
end
