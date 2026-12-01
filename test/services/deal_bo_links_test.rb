require "test_helper"

class DealBoLinksTest < ActiveSupport::TestCase
  FakeClient = Struct.new(:rows, :queries) do
    def query(sql)
      queries << sql
      rows
    end
  end

  test "reads each deal's BO records by its BO id, quotes, HubSpot company and SIRET, as KAM Éligible" do
    client = FakeClient.new([
      { "deal_id" => "12", "user_pro_id" => 30 }, { "deal_id" => "12", "user_pro_id" => 11 }, { "deal_id" => "16", "user_pro_id" => 7 }
    ], [])
    links = DealBoLinks.new(client: client, dataset: "BI_EU", cache: ActiveSupport::Cache::MemoryStore.new).read([ "16", "12", "12", nil, "x'1" ])
    assert_equal({ "12" => [ 11, 30 ], "16" => [ 7 ] }, links)
    sql = client.queries.first
    assert_includes sql, "IN UNNEST(['12', '16'])", "only digits reach the query"
    %w[hs_deals hs_companies user_pros quotation_demands properties_id_du_prospect_bo properties_hoggo_id siret].each { |part| assert_includes sql, part }
  end

test "by name: only exact names of BO clients, and a single group per deal" do
  client = FakeClient.new([ { "deal_id" => "12", "user_pro_id" => 40 }, { "deal_id" => "12", "user_pro_id" => 41 } ], [])
  links = DealBoLinks.new(client: client, dataset: "BI_EU", cache: ActiveSupport::Cache::MemoryStore.new).read_by_name([ "12", "x" ])
  assert_equal({ "12" => [ 40, 41 ] }, links)
  sql = client.queries.first
  assert_includes sql, "IN UNNEST(['12'])"
  assert_includes sql, "u.group_key = c.name OR u.social_key = c.name", "an exact match, never a partial one"
  assert_includes sql, "HAVING COUNT(DISTINCT group_key) = 1", "two groups of the same name: none"
  assert_includes sql, "contract_status = 'Actif'", "only BO clients"
  assert_empty DealBoLinks.new(client: client, cache: ActiveSupport::Cache::MemoryStore.new).read_by_name([])
end

test "asks nothing without any deal" do
    client = FakeClient.new([], [])
    assert_empty DealBoLinks.new(client: client, cache: ActiveSupport::Cache::MemoryStore.new).read([ nil, "" ])
    assert_empty client.queries
  end
end
