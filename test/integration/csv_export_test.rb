require "test_helper"

class CsvExportTest < ActionDispatch::IntegrationTest
  setup do
    @admin = User.create!(email: "admin-csv@example.com", name: "Admin CSV", admin: true, active: true)
    @am = User.create!(email: "am-csv@example.com", name: "AM CSV", admin: false, active: true)

    @company = Company.create!(name: "Client Accentué", user: @am)
    @produit = ProduitDeal.create!(company: @company, produit: "Mutuelle", college: "Cadre", assureur: "AXA",
      identifiant: "csv-1", arr: 10_000, taux: 2, statut_renouvellement: "En cours")
    @upsell = UpsellDeal.create!(company: @company, produit: "Prévoyance", nombre_salaries: 20,
      probabilite_signature: 50, statut_signature: "En cours")
  end

  test "Mon portefeuille's export includes a UTF-8 BOM so Excel renders accents correctly" do
    sign_in @am
    get export_produits_portfolio_path
    assert_response :success
    assert @response.body.b.start_with?("\xEF\xBB\xBF".b), "expected a UTF-8 BOM at the start of the CSV"
    assert_match "Cadre", @response.body
  end

  test "Mon portefeuille's export omits the ID externe column for a non-admin AM" do
    sign_in @am
    get export_produits_portfolio_path
    assert_response :success
    assert_no_match "ID externe", @response.body
    assert_no_match "csv-1", @response.body
  end

  test "Mon portefeuille's export includes the ID externe column for an admin" do
    sign_in @admin
    get export_produits_portfolio_path(user_id: @am.id)
    assert_response :success
    assert_match "ID externe", @response.body
    assert_match "csv-1", @response.body
  end

  test "Vue globale's upsells export lists every AM's upsells with a BOM" do
    sign_in @admin
    get export_upsells_pilotage_path
    assert_response :success
    assert @response.body.b.start_with?("\xEF\xBB\xBF".b)
    assert_match "Client Accentué", @response.body
    assert_match "AM CSV", @response.body
    assert_match "Prévoyance", @response.body
  end

  test "Vue globale's produits export lists every AM's produits with a BOM" do
    sign_in @admin
    get export_produits_pilotage_path
    assert_response :success
    assert @response.body.b.start_with?("\xEF\xBB\xBF".b)
    assert_match "Client Accentué", @response.body
    assert_match "AM CSV", @response.body
    assert_match "csv-1", @response.body
  end

  # Follows each table's own "Exporter CSV" link from the unfiltered page (the URL a user actually clicks)
  # rather than hitting the export route bare: the risque link used to carry risque_manque_offres=false,
  # which the export read as "filter on", silently keeping only the companies flagged for lack of offers.
  test "every Vue globale export link, unfiltered, exports every row of its table" do
    companies = 12.times.map do |i|
      company = Company.create!(name: "Client Export #{i}", user: @am)
      ProduitDeal.create!(company: company, produit: "Mutuelle", college: "Cadre", assureur: "AXA",
        identifiant: "exp-#{i}", arr: 1_000, taux: 0, statut_renouvellement: "En cours", risque_churn: 20)
      ProduitDeal.create!(company: company, produit: "Prévoyance", college: "Cadre", assureur: "AXA",
        identifiant: "exp-churn-#{i}", arr: 500, taux: 0, statut_renouvellement: ProduitDeal::CHURNED)
      UpsellDeal.create!(company: company, produit: "Prévoyance", nombre_salaries: 5,
        probabilite_signature: 50, statut_signature: "En cours")
      company
    end
    companies.first.update!(risque_manque_offres: true)

    sign_in @admin
    get pilotage_path
    assert_response :success
    links = %w[export_risque export_produits export_upsells export_churn].index_with do |action|
      @response.body[%r{href="(/pilotage/#{action}[^"]*)"}, 1].tap { |h| assert h, "no #{action} link" }
    end

    links.each do |action, href|
      get CGI.unescapeHTML(href)
      assert_response :success
      companies.each { |c| assert_match "#{c.name};", @response.body, "#{action} is missing #{c.name}" }
    end
  end

  # Each export must hold exactly the rows of its table under the filters the user picked (and whatever page,
  # page size or sort the table is on): follows the "Exporter CSV" link of the filtered page, as a click would.
  test "every export link, filtered, exports exactly the rows of its table" do
    other_am = User.create!(email: "am2-csv@example.com", name: "AM2 CSV", admin: false, active: true)
    20.times do |i|
      company = Company.create!(name: "Client Filtre #{i}", user: i.even? ? @am : other_am, risque_manque_offres: i % 3 == 0)
      ProduitDeal.create!(company: company, produit: ProduitDeal::PRODUITS[i % ProduitDeal::PRODUITS.size], college: "Cadre",
        assureur: ProduitDeal::ASSUREURS[i % ProduitDeal::ASSUREURS.size], identifiant: "f-#{i}", arr: 1_000 + i, taux: i % 7,
        statut_renouvellement: ProduitDeal::STATUTS_RENOUVELLEMENT[i % ProduitDeal::STATUTS_RENOUVELLEMENT.size],
        risque_churn: (i % 4) * 10)
      ProduitDeal.create!(company: company, produit: "Prévoyance", college: "Cadre", assureur: "AXA", identifiant: "fc-#{i}",
        arr: 500, taux: 0, statut_renouvellement: ProduitDeal::CHURNED,
        churn_reason: (ProduitDeal::CHURN_REASONS[i % ProduitDeal::CHURN_REASONS.size] if i.odd?))
      UpsellDeal.create!(company: company, produit: UpsellDeal::PRODUITS[i % UpsellDeal::PRODUITS.size], nombre_salaries: 5,
        probabilite_signature: 50, statut_signature: UpsellDeal::STATUTS_SIGNATURE[i % UpsellDeal::STATUTS_SIGNATURE.size])
    end
    paging = ->(prefix) { { "#{prefix}_page" => "2", "#{prefix}_size" => "10", "#{prefix}_sort" => "nom", "#{prefix}_dir" => "desc" } }

    cases = {
      [ :@rque_pager, "export_risque" ] => [
        { risque_q: "Filtre 1" }, { risque_ams: [ "AM CSV" ], risque_roles: [ "KAM" ] }, { risque_manque_offres: "1" },
        { risque_statuts: [ ProduitDeal::STATUTS_RENOUVELLEMENT.first ] }, { risque_referents: [ PilotageController::NO_REFERENT ] },
        paging.("rque") ],
      [ :@gprod_pager, "export_produits" ] => [
        { produit_q: "Filtre 1" }, { produit_ams: [ "AM CSV" ] }, { produit_produits: [ ProduitDeal::PRODUITS.first ] },
        { produit_assureurs: [ ProduitDeal::ASSUREURS.first ] }, { produit_taux_min: "2", produit_taux_max: "4" },
        { produit_statuts: [ ProduitDeal::CHURNED ] }, paging.("gprod") ],
      [ :@ups_pager, "export_upsells" ] => [
        { upsell_q: "Filtre 1" }, { upsell_ams: [ "AM2 CSV" ] }, { upsell_produits: [ UpsellDeal::PRODUITS.first ] },
        { upsell_statuts: [ UpsellDeal::STATUTS_SIGNATURE.first ] }, paging.("gups") ],
      [ :@gchurn_pager, "export_churn" ] => [
        { churn_q: "Filtre 1" }, { churn_ams: [ "AM CSV" ] }, { churn_raisons: [ PilotageController::NOT_QUALIFIED ] },
        { churn_assureurs: [ "AXA" ] }, paging.("gchurn") ]
    }

    sign_in @admin
    cases.each do |(pager, action), filters|
      filters.each { |f| assert_export_matches_table(pilotage_path(f), pager, "/pilotage/#{action}") }
    end
    [ { ren_q: "Filtre 2" }, { ren_produits: [ ProduitDeal::PRODUITS.first ] }, { ren_taux_min: "0", ren_taux_max: "3" },
      { ren_statuts: [ ProduitDeal::CHURNED ] }, paging.("ren") ].each do |f|
      assert_export_matches_table(portfolio_path(f.merge(user_id: @am.id)), :@ren_pager, "/portfolio/export_produits")
    end
  end

  private

  def assert_export_matches_table(page_path, pager_ivar, export_path)
    get page_path
    assert_response :success
    expected = controller.instance_variable_get(pager_ivar).total_count
    href = @response.body[%r{href="(#{Regexp.escape(export_path)}[^"]*)"}, 1]
    assert href, "no #{export_path} link on #{page_path}"
    get CGI.unescapeHTML(href)
    assert_response :success
    rows = @response.body.delete_prefix("\xEF\xBB\xBF").lines.size - 1
    assert_equal expected, rows, "#{export_path} from #{page_path}"
  end
end
