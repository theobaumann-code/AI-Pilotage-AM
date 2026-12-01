require "test_helper"

class ArrDealContextTest < ActiveSupport::TestCase
  FakeClient = Struct.new(:rows, :queries) do
    def query(sql)
      queries << sql
      rows
    end
  end

  test "reads the contracts' start dates and the user pros' Responsable AM from the BI" do
    client = FakeClient.new([
      { "kind" => "contract", "id" => 1, "start_date" => "2026-03-01", "am_name" => nil, "affiliates" => 42 },
      { "kind" => "user_pro", "id" => 11, "start_date" => nil, "am_name" => "Claire AM", "affiliates" => nil },
      { "kind" => "user_pro", "id" => 12, "start_date" => nil, "am_name" => nil, "affiliates" => nil }
    ], [])
    result = ArrDealContext.new(client: client, dataset: "BI_EU", cache: ActiveSupport::Cache::MemoryStore.new)
      .read(contract_ids: [ 1, "1", nil ], user_pro_ids: [ 12, 11 ])
    assert_equal({ 1 => "2026-03-01" }, result.start_dates)
    assert_equal({ 11 => "Claire AM", 12 => nil }, result.am_names)
    assert_equal({ 1 => 42 }, result.affiliates)
    sql = client.queries.first
    assert_includes sql, "ARRAY<INT64>[1]"
    assert_includes sql, "ARRAY<INT64>[11, 12]"
    assert_includes sql, "groups_bo"
    assert_includes sql, "health_mutual_affiliations"
    assert_includes sql, "provident_insurance_affiliations"
  end

  test "asks nothing without any contract" do
    client = FakeClient.new([], [])
    result = ArrDealContext.new(client: client, cache: ActiveSupport::Cache::MemoryStore.new).read(contract_ids: [], user_pro_ids: [])
    assert_empty result.start_dates
    assert_empty client.queries
  end
end
