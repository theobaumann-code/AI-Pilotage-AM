require "test_helper"

class AmLeaderboardExportTest < ActionDispatch::IntegrationTest
  parallelize(workers: 1)
  setup do
    @previous_token = ENV["SALESOUTBOUND_AM_BOARD_TOKEN"]
    ENV["SALESOUTBOUND_AM_BOARD_TOKEN"] = "test-board-token"
    AppSetting.create!(annee_en_cours: 2026)
    @am = User.create!(name: "Board AM", email: "board-am@example.com")
    @reader = User.create!(name: "Board reader", email: "board-reader@example.com", reader: true)
    company = Company.create!(name: "Board client", user: @am)
    company.produit_deals.create!(produit: "Mutuelle", college: "Ensemble du personnel", assureur: "AXA",
      statut_renouvellement: "Augmenté", taux: 10, arr: 1000, risque_churn: 20)
    company.produit_deals.create!(produit: "Prévoyance", college: "Cadre", assureur: "AXA",
      statut_renouvellement: "Churné", arr: 500)
    @signed = company.upsell_deals.create!(produit: "Prévoyance", nombre_salaries: 10, statut_signature: "Signé")
    company.upsell_deals.create!(produit: "Mutuelle", nombre_salaries: 20, statut_signature: "En cours", probabilite_signature: 50)
  end

  teardown { ENV["SALESOUTBOUND_AM_BOARD_TOKEN"] = @previous_token }

  test "requires its own token and fails closed without configuration" do
    get "/api/internal/am-leaderboard"
    assert_response :unauthorized
    get "/api/internal/am-leaderboard", headers: { "Authorization" => "Bearer wrong" }
    assert_response :unauthorized
    ENV.delete("SALESOUTBOUND_AM_BOARD_TOKEN")
    get "/api/internal/am-leaderboard", headers: auth
    assert_response :unauthorized
  end

  test "exports the Vue globale figures of each AM and the signed upsells without writing" do
    expected = PortfolioSummary.vue_globale(ams: [ @am.name ])
    assert_no_difference [ "Deal.count", "User.count" ] do
      get "/api/internal/am-leaderboard", headers: auth
    end
    assert_response :success
    assert_equal "no-store", response.headers["Cache-Control"]
    data = response.parsed_body
    assert_equal 2026, data["campaignYear"]
    row = data["ams"].find { |am| am["name"] == @am.name }
    assert_in_delta expected.nrr_actual, row["nrr"], 0.01
    assert_in_delta expected.nrr, row["nrrProjected"], 0.01
    assert_in_delta expected.churn_rate, row["churnRate"], 0.01
    assert_in_delta 500, row["churned"], 0.01
    assert_in_delta expected.churn_total, row["churnProjected"], 0.01
    assert_in_delta 700, row["churnProjected"], 0.01
    assert_in_delta expected.churn_total_rate, row["churnProjectedRate"], 0.01
    assert_in_delta @signed.upsell_amount, row["upsellSigned"], 0.01
    assert_not data["ams"].any? { |am| am["name"] == @reader.name }
    assert_equal [ [ "Board client", "Board AM", 10 ] ], data["signedUpsells"].map { |u| u.values_at("company", "am", "employees") }
  end

  private

  def auth
    { "Authorization" => "Bearer test-board-token" }
  end
end
