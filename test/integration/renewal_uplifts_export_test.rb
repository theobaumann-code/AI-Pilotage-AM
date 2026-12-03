require "test_helper"

class RenewalUpliftsExportTest < ActionDispatch::IntegrationTest
  parallelize(workers: 1)
  setup do
    @previous_token = ENV["ANALYTICS_RENEWAL_UPLIFTS_TOKEN"]
    ENV["ANALYTICS_RENEWAL_UPLIFTS_TOKEN"] = "test-read-token"
    AppSetting.create!(annee_en_cours: 2026)
    user = User.create!(name: "Export reader", email: "export-reader@example.com")
    @company = Company.create!(name: "Export test", user: user)
    @deal = @company.produit_deals.create!(produit: "Mutuelle", college: "Ensemble du personnel",
      assureur: "AXA", identifiant: "test-export", statut_renouvellement: "Augmenté", taux: 8.5, arr: 100)
    @company.produit_deals.create!(produit: "Prévoyance", college: "Cadre", assureur: "AXA",
      statut_renouvellement: "Nouveau contrat", taux: 15, arr: 200)
  end

  teardown { ENV["ANALYTICS_RENEWAL_UPLIFTS_TOKEN"] = @previous_token }

  test "requires the dedicated token and fails closed without configuration" do
    get "/api/internal/renewal-uplifts", params: { campaign_year: 2026 }
    assert_response :unauthorized
    get "/api/internal/renewal-uplifts", params: { campaign_year: 2026 }, headers: { "Authorization" => "Bearer wrong" }
    assert_response :unauthorized
    ENV.delete("ANALYTICS_RENEWAL_UPLIFTS_TOKEN")
    get "/api/internal/renewal-uplifts", params: { campaign_year: 2026 }, headers: auth
    assert_response :unauthorized
  end

  test "exports only confirmed increases with the campaign and percent unit" do
    assert_no_difference "Deal.count" do
      get "/api/internal/renewal-uplifts", params: { campaign_year: 2026 }, headers: auth
    end
    assert_response :success
    data = response.parsed_body
    assert_equal 2027, data["priceYear"]
    assert_equal 2026, data["campaignYear"]
    assert_equal [ @deal.id.to_s ], data["rows"].map { |row| row["id"] }
    assert_equal 8.5, data["rows"].first["ratePercent"]
    assert_equal "no-store", response.headers["Cache-Control"]
    assert_not data["rows"].first.key?("arr")
    assert_not data.key?("inProgressRows")
    assert_not data.key?("weighting")
  end

  test "exports an Augmentation particulière as a confirmed increase with its own status" do
    particular = @company.produit_deals.create!(produit: "Prévoyance", college: "Non cadre", assureur: "AXA",
      statut_renouvellement: "Augmentation particulière", taux: 16, arr: 300)
    get "/api/internal/renewal-uplifts", params: { campaign_year: 2026 }, headers: auth
    assert_response :success
    rows = response.parsed_body["rows"]
    assert_equal [ @deal.id.to_s, particular.id.to_s ], rows.map { |row| row["id"] }
    assert_equal [ "Augmenté", "Augmentation particulière" ], rows.map { |row| row["status"] }
    assert_equal 16.0, rows.last["ratePercent"]
  end

  test "opt-in separates pending rates including zero and exports the unfiltered ARR weighting" do
    maintenance = @company.produit_deals.create!(produit: "Mutuelle", college: "Cadre", assureur: "AXA",
      statut_renouvellement: "En cours", taux: 0, arr: 400)
    pending = @company.produit_deals.create!(produit: "Prévoyance", college: "Non cadre", assureur: "AXA",
      statut_renouvellement: "En cours", taux: 10, arr: 500)
    before = ProduitDeal.order(:id).pluck(:id, :statut_renouvellement, :taux, :updated_at)
    get "/api/internal/renewal-uplifts", params: { campaign_year: 2026, include_in_progress: "true" }, headers: auth
    assert_response :success
    data = response.parsed_body
    assert_equal [ @deal.id.to_s ], data["rows"].map { |row| row["id"] }
    assert_equal [ maintenance.id.to_s, pending.id.to_s ], data["inProgressRows"].map { |row| row["id"] }
    assert_equal [ 0, 10 ], data["inProgressRows"].map { |row| row["ratePercent"] }
    assert data["inProgressRows"].all? { |row| row["status"] == "En cours" && !row.key?("arr") }
    assert_equal 1200, data.dig("weighting", "annualArr")
    assert_in_delta 88.5, data.dig("weighting", "gain"), 0.000001
    statuses = data.dig("weighting", "byStatus").index_by { |row| row["status"] }
    assert_equal 900, statuses.dig("En cours", "annualArr")
    assert_equal 50, statuses.dig("En cours", "gain")
    assert_equal 30, statuses.dig("Nouveau contrat", "gain")
    assert_equal 4, statuses.values.sum { |row| row["rows"] }
    assert_equal before, ProduitDeal.order(:id).pluck(:id, :statut_renouvellement, :taux, :updated_at)
  end

  test "opt-in exports the products settled on a new contract without changing them" do
    before = ProduitDeal.order(:id).pluck(:id, :statut_renouvellement, :taux, :updated_at)
    get "/api/internal/renewal-uplifts", params: { campaign_year: 2026, include_new_contracts: "true" }, headers: auth
    assert_response :success
    data = response.parsed_body
    assert_equal [ @deal.id.to_s ], data["rows"].map { |row| row["id"] }
    assert_equal [ [ "Prévoyance", "Cadre", "AXA", "Nouveau contrat" ] ],
      data["newContractRows"].map { |row| row.values_at("product", "college", "insurer", "status") }
    assert_not data["newContractRows"].first.key?("arr")
    assert_not data.key?("inProgressRows")
    assert_equal before, ProduitDeal.order(:id).pluck(:id, :statut_renouvellement, :taux, :updated_at)
  end

  test "opt-in exports lost products with their subi status, apart from the confirmed rows" do
    lost = @company.produit_deals.create!(produit: "Mutuelle", college: "Cadre", assureur: "AXA",
      statut_renouvellement: "Churné", arr: 300)
    subi = @company.produit_deals.create!(produit: "Prévoyance", college: "Non cadre", assureur: "AXA",
      statut_renouvellement: "Churné (subi)", arr: 50)
    get "/api/internal/renewal-uplifts", params: { campaign_year: 2026, include_churn: "true" }, headers: auth
    assert_response :success
    data = response.parsed_body
    assert_equal [ @deal.id.to_s ], data["rows"].map { |row| row["id"] }
    assert_equal [ [ lost.id.to_s, "Churné" ], [ subi.id.to_s, "Churné (subi)" ] ],
      data["churnRows"].map { |row| [ row["id"], row["status"] ] }
    assert data["churnRows"].none? { |row| row.key?("arr") }
    get "/api/internal/renewal-uplifts", params: { campaign_year: 2026 }, headers: auth
    assert_not response.parsed_body.key?("churnRows")
  end

  test "pending extension requires the same dedicated authentication" do
    get "/api/internal/renewal-uplifts", params: { campaign_year: 2026, include_in_progress: "true" }
    assert_response :unauthorized
  end

  test "rejects a different campaign and exposes no mutation route" do
    get "/api/internal/renewal-uplifts", params: { campaign_year: 2027 }, headers: auth
    assert_response :conflict
    assert_equal "campaign_mismatch", response.parsed_body["error"]
    assert_raises(ActionController::RoutingError) do
      Rails.application.routes.recognize_path("/api/internal/renewal-uplifts", method: :post)
    end
  end

  test "cross-sell export is authenticated and limited to the current campaign" do
    get "/api/internal/cross-sell", params: { campaign_year: 2026 }
    assert_response :unauthorized
    get "/api/internal/cross-sell", params: { campaign_year: 2026 }, headers: { "Authorization" => "Bearer wrong" }
    assert_response :unauthorized
    get "/api/internal/cross-sell", params: { campaign_year: 2027 }, headers: auth
    assert_response :conflict
    assert_raises(ActionController::RoutingError) do
      Rails.application.routes.recognize_path("/api/internal/cross-sell", method: :post)
    end
  end

  test "cross-sell export returns numeric signed and probability-weighted projected ARR without changing deals" do
    @company.upsell_deals.create!(produit: "Prévoyance", nombre_salaries: 100, statut_signature: "Signé", probabilite_signature: 5)
    @company.upsell_deals.create!(produit: "Prévoyance", nombre_salaries: 200, statut_signature: "En cours", probabilite_signature: 25)
    @company.upsell_deals.create!(produit: "Prévoyance", nombre_salaries: 300, statut_signature: "Perdu", probabilite_signature: 0)
    before = UpsellDeal.order(:id).pluck(:id, :arr, :probabilite_signature, :updated_at)
    get "/api/internal/cross-sell", params: { campaign_year: 2026 }, headers: auth
    assert_response :success
    data = response.parsed_body
    assert_equal 2026, data["campaignYear"]
    assert_equal 1, data["schemaVersion"]
    assert_in_delta 3420, data["signedArr"], 0.001
    assert_in_delta 5130, data["projectedArr"], 0.001
    assert_equal %w[byAccountManager campaignYear fetchedAt projectedArr schemaVersion signedArr], data.keys.sort
    assert_equal [ { "accountManager" => "Export reader", "projectedArr" => 5130.0, "signedArr" => 3420.0,
      "projectedByRisk" => { "health" => 0.0, "provident" => 5130.0 } } ],
      data["byAccountManager"].map { |row| row.merge("projectedArr" => row["projectedArr"].round(3), "signedArr" => row["signedArr"].round(3),
        "projectedByRisk" => row["projectedByRisk"].transform_values { |value| value.round(3) }) }
    assert_equal "no-store", response.headers["Cache-Control"]
    assert_equal before, UpsellDeal.order(:id).pluck(:id, :arr, :probabilite_signature, :updated_at)
  end

  test "churn risk rows list products still there that the AM sees at risk, with the probability" do
    risky = @company.produit_deals.create!(produit: "Mutuelle", college: "Cadre", assureur: "Generali",
      statut_renouvellement: "En cours", taux: 7, arr: 300, risque_churn: 70)
    @company.produit_deals.create!(produit: "Prévoyance", college: "Non cadre", assureur: "Generali",
      statut_renouvellement: "Churné", taux: 0, arr: 50, risque_churn: 100)
    get "/api/internal/renewal-uplifts", params: { campaign_year: 2026 }, headers: auth
    assert_not response.parsed_body.key?("churnRiskRows")
    get "/api/internal/renewal-uplifts", params: { campaign_year: 2026, include_churn_risk: "true" }, headers: auth
    assert_response :success
    data = response.parsed_body
    assert_equal [ risky.id.to_s ], data["churnRiskRows"].map { |row| row["id"] }
    assert_equal 70.0, data["churnRiskRows"].first["churnRiskPercent"]
    assert_equal [ @deal.id.to_s ], data["rows"].map { |row| row["id"] }, "confirmed rows are unchanged"
    assert_not data.key?("inProgressRows")
  end

  test "active rows list every product still followed, with its churn probability, zero included" do
    @company.produit_deals.create!(produit: "Mutuelle", college: "Cadre", assureur: "Generali",
      statut_renouvellement: "En cours", taux: 5, arr: 300, risque_churn: 0)
    @company.produit_deals.create!(produit: "Prévoyance", college: "Non cadre", assureur: "Generali",
      statut_renouvellement: "Churné", taux: 0, arr: 50, risque_churn: 100)
    get "/api/internal/renewal-uplifts", params: { campaign_year: 2026 }, headers: auth
    assert_not response.parsed_body.key?("activeRows")
    get "/api/internal/renewal-uplifts", params: { campaign_year: 2026, include_active: "true" }, headers: auth
    assert_response :success
    rows = response.parsed_body["activeRows"]
    assert_equal [ "Augmenté", "En cours", "Nouveau contrat" ], rows.map { |row| row["status"] }.sort
    assert_equal [ 0.0 ], rows.map { |row| row["churnRiskPercent"] }.uniq
  end

  test "cross-sell per AM follows an upsell reassigned to another AM" do
    other = User.create!(name: "Autre AM", email: "autre-am@example.com")
    @company.upsell_deals.create!(produit: "Prévoyance", nombre_salaries: 100, statut_signature: "Signé", probabilite_signature: 100)
    @company.upsell_deals.create!(produit: "Prévoyance", nombre_salaries: 100, statut_signature: "Signé", probabilite_signature: 100, user: other)
    get "/api/internal/cross-sell", params: { campaign_year: 2026 }, headers: auth
    assert_response :success
    rows = response.parsed_body["byAccountManager"].to_h { |row| [ row["accountManager"], row["projectedArr"].round(3) ] }
    assert_equal({ "Autre AM" => 3420.0, "Export reader" => 3420.0 }, rows)
    assert_in_delta rows.values.sum, response.parsed_body["projectedArr"], 0.001
  end

  test "cross-sell per AM splits a Mutuelle/Prévoyance upsell like its per-employee rates" do
    @company.upsell_deals.create!(produit: "Mutuelle/Prévoyance", nombre_salaries: 100, statut_signature: "Signé", probabilite_signature: 100)
    @company.upsell_deals.create!(produit: "Mutuelle", nombre_salaries: 10, statut_signature: "En cours", probabilite_signature: 50)
    get "/api/internal/cross-sell", params: { campaign_year: 2026 }, headers: auth
    row = response.parsed_body["byAccountManager"].sole
    mutuelle = UpsellDeal.rate_per_employee_for("Mutuelle")
    assert_in_delta mutuelle * 100 + mutuelle * 10 * 0.5, row["projectedByRisk"]["health"], 0.01
    assert_in_delta UpsellDeal.rate_per_employee_for("Prévoyance") * 100, row["projectedByRisk"]["provident"], 0.01
    assert_in_delta row["projectedArr"], row["projectedByRisk"].values.sum, 0.01
  end

  test "terminations opt-in lists the Suivi des résiliations deals, upsells on their way and exclusions included" do
    to_terminate = @company.produit_deals.create!(produit: "Mutuelle", college: "Cadre", assureur: "AXA",
      identifiant: "123456789", statut_renouvellement: "En cours", a_resilier: true)
    upsell = @company.upsell_deals.create!(produit: "Mutuelle", nombre_salaries: 10, statut_signature: "Go Client", probabilite_signature: 80)
    @company.upsell_deals.create!(produit: "Prévoyance", nombre_salaries: 10, statut_signature: "Non démarré", probabilite_signature: 10)
    new_contract = ProduitDeal.find_by!(statut_renouvellement: "Nouveau contrat")
    TerminationExclusion.create!(deal: new_contract, kind: "excluded", reason: "Autre fiche BO", user: @company.user)
    TerminationExclusion.create!(deal: to_terminate, kind: "signed", user: @company.user)
    get "/api/internal/renewal-uplifts", params: { campaign_year: 2026 }, headers: auth
    assert_not response.parsed_body.key?("terminationRows")
    assert_no_difference [ "Deal.count", "TerminationExclusion.count" ] do
      get "/api/internal/renewal-uplifts", params: { campaign_year: 2026, include_terminations: "true" }, headers: auth
    end
    assert_response :success
    rows = response.parsed_body["terminationRows"].index_by { |row| row["id"] }
    assert_equal [ new_contract, to_terminate, upsell ].map { |d| d.id.to_s }.sort, rows.keys.sort
    assert_equal({ "kind" => "produit", "status" => "En cours", "aResilier" => true, "externalId" => "123456789",
                   "college" => "Cadre", "excluded" => false, "forcedSigned" => true, "accountManager" => "Export reader" },
                 rows[to_terminate.id.to_s].slice("kind", "status", "aResilier", "externalId", "college", "excluded", "forcedSigned", "accountManager"))
    assert rows[new_contract.id.to_s]["excluded"]
    assert_equal [ "upsell", "Go Client", false, nil ], rows[upsell.id.to_s].values_at("kind", "status", "aResilier", "college")
  end

  test "onboardings opt-in lists every onboarding card with its appointment date" do
    am = User.create!(email: "am-export@sidecare.com", name: "Claire AM", active: true, poste: User::POSTE_AM)
    dated = HubspotDealAssignment.create!(hubspot_deal_id: "901", deal_name: "Garage Delta", user: am,
      date_rdv: Date.new(2026, 12, 10), created_at: Time.zone.parse("2026-11-02 10:00"))
    HubspotDealAssignment.create!(source: "inbound", deal_name: "Inbound Epsilon", user: am)
    get "/api/internal/renewal-uplifts", params: { campaign_year: 2026 }, headers: auth
    assert_not response.parsed_body.key?("onboardingRows")
    assert_no_difference "HubspotDealAssignment.count" do
      get "/api/internal/renewal-uplifts", params: { campaign_year: 2026, include_onboardings: "true" }, headers: auth
    end
    assert_response :success
    rows = response.parsed_body["onboardingRows"]
    assert_equal 2, rows.size
    assert_equal({ "hubspotDealId" => "901", "dealName" => "Garage Delta", "source" => "hubspot", "dateRdv" => "2026-12-10",
                   "onboardingStep" => "Onboarding à faire", "onboardingAt" => nil, "assignedAt" => dated.created_at.iso8601 },
                 rows.first)
    assert_equal [ nil, "inbound", nil ], rows.last.values_at("hubspotDealId", "source", "dateRdv")
    # Renewals ("Nouveau contrat" companies): the mail date of their Démarches de renouvellement card.
    assert_equal [ { "clientName" => "Export test", "step" => NewContractOnboarding::STEPS.first, "mailSentOn" => nil } ],
                 response.parsed_body["renewOnboardingRows"]
    NewContractOnboarding.create!(company: @company, step: "Signature en attente", mail_sent_on: Date.new(2026, 11, 20))
    get "/api/internal/renewal-uplifts", params: { campaign_year: 2026, include_onboardings: "true" }, headers: auth
    assert_equal [ { "clientName" => "Export test", "step" => "Signature en attente", "mailSentOn" => "2026-11-20" } ],
                 response.parsed_body["renewOnboardingRows"]
  end

  private

  def auth
    { "Authorization" => "Bearer test-read-token" }
  end
end
