require "test_helper"

class BoSubscriptionsTest < ActiveSupport::TestCase
  FakeLinks = Struct.new(:found) do
    def read(_ids) = found
  end

  FakeClient = Struct.new(:rows, :sqls) do
    def query(sql)
      sqls << sql
      rows
    end
  end

  def contract(deal, type, name, college, status)
    { "deal_id" => deal, "type" => "Company#{type}InternalContract", "product_name" => name, "college" => college,
      "subscription_status" => status }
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

  test "no BO record at all: no query" do
    client = FakeClient.new([], [])
    cards = BoSubscriptions.new(client: client, links: FakeLinks.new({})).read(%w[12])
    assert_equal [], cards["12"].products
    assert_empty client.sqls
  end
end
