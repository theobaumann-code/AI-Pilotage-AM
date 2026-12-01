require "test_helper"

class BoSubscriptionsTest < ActiveSupport::TestCase
  FakeLinks = Struct.new(:found, :by_name) do
    def read(_ids) = found
    def read_by_name(ids) = (by_name || {}).slice(*ids)
  end

  FakeClient = Struct.new(:rows, :sqls) do
    def query(sql)
      sqls << sql
      rows
    end
  end

  def contract(deal, type, name, college, status, ops = 0)
    { "deal_id" => deal, "type" => "Company#{type}InternalContract", "product_name" => name, "college" => college,
      "subscription_status" => status, "operation_status" => ops }
  end

  test "a product takes the best status of its contracts; a card is signed once all its products are" do
    rows = [ contract("12", "HealthMutual", "MH - Sur mesure", "Cadres", 0),
             contract("12", "HealthMutual", "MH - Sur mesure", "Cadres", 4),
             contract("12", "ProvidentInsurance", "Allianz", "Non Cadres", 3),
             contract("16", "ProvidentInsurance", "Generali", "Ensemble du personnel", 5),
             contract("17", "HealthMutual", "AXA", "Cadres", 8) ]
    client = FakeClient.new(rows, [])
    cards = BoSubscriptions.new(client: client, links: FakeLinks.new({ "12" => [ 501 ], "16" => [ 502 ], "17" => [ 503 ] }),
                                cache: ActiveSupport::Cache::NullStore.new).read(%w[12 16 17 18])

    assert_equal [ [ "Prévoyance · Allianz · Non Cadres", "En attente de signature" ], [ "Santé · MH - Sur mesure · Cadres", "Signé" ] ],
                 cards["12"].products.map { |p| [ p.label, p.status ] }
    assert_equal "En attente de signature", cards["12"].status
    assert_equal "Signé", cards["16"].status
    assert_equal "Souscription non démarrée", cards["17"].status, "a canceled contract has not started"
    assert_equal [], cards["18"].products, "no BO record: no product"
    assert_equal "Souscription non démarrée", cards["18"].status
    assert_match "STRUCT('12' AS deal_id, 501 AS user_pro_id)", client.sqls.first
  end

  test "a product is set up once one of its contracts is past « Contrat à revoir »" do
    rows = [ contract("12", "HealthMutual", "MH", "Cadres", 5, 0), contract("12", "HealthMutual", "MH", "Cadres", 5, 3),
             contract("12", "ProvidentInsurance", "Allianz", "Cadres", 5, 0),
             contract("16", "ProvidentInsurance", "Generali", "Cadres", 5, 2),
             contract("17", "HealthMutual", "AXA", "Cadres", 3, nil) ]
    cards = BoSubscriptions.new(client: FakeClient.new(rows, []), links: FakeLinks.new({ "12" => [ 1 ], "16" => [ 2 ], "17" => [ 3 ] }),
                                cache: ActiveSupport::Cache::NullStore.new).read(%w[12 16 17 18])
    assert_equal [ [ "Prévoyance · Allianz · Cadres", "Non paramétré" ], [ "Santé · MH · Cadres", "Paramétré" ] ],
                 cards["12"].products.map { |p| [ p.label, p.setting ] }
    assert_equal "Partiellement paramétré", cards["12"].setting_status
    assert_equal "Paramétré", cards["16"].setting_status
    assert_equal "Non paramétré", cards["17"].setting_status, "no Ops status yet: still to review"
    assert_equal "Non paramétré", cards["18"].setting_status, "no contract"
  end

test "a deal with no BO record falls back on its company's name, and says so" do
  rows = [ contract("12", "HealthMutual", "MH", "Cadres", 5), contract("16", "HealthMutual", "AXA", "Cadres", 5) ]
  client = FakeClient.new(rows, [])
  cards = BoSubscriptions.new(client: client, links: FakeLinks.new({ "12" => [ 1 ] }, { "12" => [ 9 ], "16" => [ 2 ] }),
                              cache: ActiveSupport::Cache::NullStore.new).read(%w[12 16 17])
  assert_equal "Signé", cards["16"].status
  assert cards["16"].by_name
  assert_not cards["12"].by_name, "a deal found by its links keeps them"
  assert_match "STRUCT('12' AS deal_id, 1 AS user_pro_id)", client.sqls.first
  assert_no_match(/9 AS user_pro_id/, client.sqls.first)
  assert_not cards["17"].by_name
end

test "no BO record at all: no query" do
    client = FakeClient.new([], [])
    cards = BoSubscriptions.new(client: client, links: FakeLinks.new({})).read(%w[12])
    assert_equal [], cards["12"].products
    assert_empty client.sqls
  end
end
