require "test_helper"

# "Attribution portefeuille", BI view (the default): next campaign's portfolios as the BO assigns them.
class AttributionPortefeuilleBiTest < ActionDispatch::IntegrationTest
  setup do
    @admin = User.create!(email: "admin-bi@example.com", name: "Admin Bi", admin: true, active: true)
    @am = User.create!(email: "am-bi@sidecare.com", name: "AM Bi", active: true)
    @n = 0
  end

  def account(**attrs)
    @n += 1
    BiAccount.create!({ kind: "set", bi_id: @n, name: "Compte Bi #{@n}", contracts_count: 1, user_pros_count: 2,
      synced_at: Time.current }.merge(attrs))
  end

  def rows
    @controller.instance_variable_get(:@rows).index_by { |r| r[:name] }
  end

  test "without any synced data, the page says so and offers the sync" do
    sign_in @admin
    get attribution_portefeuille_path
    assert_response :success
    assert_match "Aucune donnée BI synchronisée", @response.body
    assert_match "Synchroniser maintenant", @response.body
  end

  test "accounts land on the app user with the BO AM's e-mail; an unknown AM gets a Hors outil row" do
    account(am_email: "am-bi@sidecare.com", arr: 10_000, has_sante: true)
    account(name: "Sans Contrat Actif", am_email: "am-bi@sidecare.com", arr: 4_000, has_prevoyance: true, contracts_count: 0)
    account(am_email: "ancien@sidecare.com", am_name: "Ancien AM", arr: 6_000, has_sante: true)

    sign_in @admin
    get attribution_portefeuille_path
    assert_response :success
    am = rows["AM Bi"]
    assert_equal [ 1, 0, 10_000.0 ], [ am[:comptes], am[:churned], am[:arr] ], "the account without an active contract is dropped"
    assert_not_includes @controller.instance_variable_get(:@ent_pager).records.map { |r| r[:name] }, "Sans Contrat Actif"
    assert_no_match "Sans Contrat Actif", @response.body
    assert_equal [ 1, "Hors outil", 54 ], [ rows["Ancien AM"][:comptes], rows["Ancien AM"][:role], rows["Ancien AM"][:limit] ]
    assert_equal 16_000.0, @controller.instance_variable_get(:@totals)[:arr]
    assert_match "Dernière synchronisation BI", @response.body
    assert_no_match "tels que le BO les attribue", @response.body, "no intro text on the BI view"
    assert_no_match "dépasse", @response.body, "no over-ceiling banner on the BI view"
  end

  test "the accounts table shows ARR, risk and the missing risk as the upsell; filters still work" do
    account(name: "Sante Seule Bi", am_email: "am-bi@sidecare.com", arr: 8_000, has_sante: true, employees_count: 20)
    account(name: "Double Bi", am_email: "am-bi@sidecare.com", arr: 3_000, has_sante: true, has_prevoyance: true)

    sign_in @admin
    get attribution_portefeuille_path
    recs = @controller.instance_variable_get(:@ent_pager).records.index_by { |r| r[:name] }
    assert_equal [ "Santé", true, "Prévoyance" ], recs["Sante Seule Bi"].values_at(:risque, :upsell, :upsell_produit)
    assert_equal [ "Double risque", false ], recs["Double Bi"].values_at(:risque, :upsell)
    assert_match "Comptes suivis par un AM", @response.body
    assert_match "✓ Prévoyance", @response.body

    get attribution_portefeuille_path, params: { ent_upsell: "1" }
    assert_equal [ "Sante Seule Bi" ], @controller.instance_variable_get(:@ent_pager).records.map { |r| r[:name] }
  end

  test "each account says whether its ARR is invoiced, estimated or mixed, and how, as in Analytics" do
    estimated = { "source" => "estimation", "source_details" => %w[fee_occurrence], "confidence" => "very_high",
                  "pricing_references" => [ "Affiliations du contrat" ], "population_projections" => [] }
    account(name: "Estime Bi", am_email: "am-bi@sidecare.com", arr: 9_000, arr_estimated: 9_000, contracts_estimated: 1,
      has_sante: true, arr_source: "estimation", arr_calculation: estimated)
    account(name: "Mixte Bi", am_email: "am-bi@sidecare.com", arr: 7_000, arr_billed: 4_000, arr_estimated: 3_000,
      has_sante: true, arr_source: "mixed", arr_calculation: estimated.merge("source" => "mixed", "source_details" => %w[invoice dsn_recent]))
    account(name: "Facture Bi", am_email: "am-bi@sidecare.com", arr: 5_000, arr_billed: 5_000, has_sante: true,
      arr_source: "invoice", arr_calculation: { "source" => "invoice", "source_details" => %w[invoice], "months_invoiced" => 9 })

    sign_in @admin
    get attribution_portefeuille_path
    assert_match(/Estime Bi[\s\S]*?Estimé<\/span>\s*<small[^>]*>\s*affiliations du contrat\s*· fiabilité très élevée/, @response.body)
    assert_match(/Mixte Bi[\s\S]*?Mixte<\/span>[\s\S]*?DSN du contrat[\s\S]*?facturé 4,000 € · estimé 3,000 €/, @response.body)
    assert_match(/Facture Bi[\s\S]*?Facturé<\/span>\s*<small[^>]*>\s*dernière période complète/, @response.body)
    assert_match "9 périodes disponibles", @response.body
  end

  test "the Comptes sans AM table lists unassigned accounts over the thresholds, biggest first" do
    account(name: "Gros Sans AM", arr: 7_000, has_prevoyance: true)
    account(name: "Petit Standard", kind: "user_pro", siren: "123456789", arr: 2_500, has_sante: true, has_standard_sante: true)
    account(name: "Petit Sur Mesure", arr: 2_500, has_sante: true)
    account(name: "Suivi", am_email: "am-bi@sidecare.com", arr: 50_000)

    sign_in @admin
    get attribution_portefeuille_path
    assert_equal [ "Gros Sans AM", "Petit Standard" ], @controller.instance_variable_get(:@sam_pager).records.map(&:name)
    html = @response.body[/id="sam-table-frame">.*?<\/turbo-frame>/m]
    assert_match "Comptes sans AM", html
    assert_match "SIREN 123456789", html
    assert_no_match "Petit Sur Mesure", html

    get attribution_portefeuille_path, params: { sam_q: "petit" }
    assert_equal [ "Petit Standard" ], @controller.instance_variable_get(:@sam_pager).records.map(&:name)
  end

  test "the raw view is one click away and keeps the current campaign's data" do
    Company.create!(name: "Client Brut", user: @am)
    sign_in @admin
    get attribution_portefeuille_path(vue: "brut")
    assert_response :success
    assert_match "données brutes", @response.body
    assert_match "Client Brut", @response.body
  end

  test "a manual sync runs in the background and answers right away" do
    sign_in @admin
    assert_enqueued_with(job: BiPortfolioSyncJob) { post sync_bi_attribution_portefeuille_path }
    assert_redirected_to attribution_portefeuille_path
    assert_match "Synchronisation BI lancée", flash[:notice]
  end

  test "an admin forces an estimated account to its real invoicing, then restores the estimate" do
    variants = { "engine" => { "arr" => 9_000.0, "arr_billed" => 0.0, "arr_estimated" => 9_000.0, "contracts_estimated" => 1, "arr_source" => "estimation" },
                 "invoice" => { "arr" => 5_000.0, "arr_billed" => 5_000.0, "arr_estimated" => 0.0, "contracts_estimated" => 0, "arr_source" => "invoice" } }
    target = account(name: "Ecart Legitime", am_email: "am-bi@sidecare.com", arr: 9_000, arr_source: "estimation", arr_variants: variants)

    sign_in @admin
    get attribution_portefeuille_path
    assert_match "Forcer le facturé", @response.body

    post force_billed_attribution_portefeuille_path, params: { account_id: target.id, reason: "Avenant tarifaire" }
    assert_equal [ 5_000.0, true ], [ target.reload.arr.to_f, target.arr_forced ]
    assert_equal [ "Avenant tarifaire", @admin ], BiArrOverride.for(target).then { |o| [ o.reason, o.user ] }
    get attribution_portefeuille_path
    assert_equal 5_000.0, rows["AM Bi"][:arr]
    assert_match "Facturé forcé", @response.body
    assert_match "Avenant tarifaire", @response.body

    post unforce_billed_attribution_portefeuille_path, params: { account_id: target.id }
    assert_equal [ 9_000.0, false ], [ target.reload.arr.to_f, target.arr_forced ]
    assert_nil BiArrOverride.for(target)
  end

  test "only real admins can force an ARR" do
    target = account(am_email: "am-bi@sidecare.com", arr: 9_000, arr_variants: { "engine" => { "arr" => 9_000.0 }, "invoice" => { "arr" => 5_000.0 } })
    sign_in @am
    post force_billed_attribution_portefeuille_path, params: { account_id: target.id }
    assert_redirected_to root_path
    assert_equal 9_000.0, target.reload.arr.to_f
  end

  test "only real admins can sync" do
    sign_in @am
    post sync_bi_attribution_portefeuille_path
    assert_redirected_to root_path
  end

  def export_csv(**params)
    get export_attribution_portefeuille_path(**params)
    assert_response :success
    assert_equal "text/csv", @response.media_type
    CSV.parse(@response.body.delete_prefix("\xEF\xBB\xBF"), col_sep: ";")
  end

  test "each table exports as CSV with the filters, suivi and sort in use, every page at once" do
    account(name: "Sante Seule Bi", am_email: "am-bi@sidecare.com", arr: 8_000, has_sante: true, employees_count: 20)
    account(name: "Double Bi", am_email: "am-bi@sidecare.com", arr: 3_000, has_sante: true, has_prevoyance: true)
    account(name: "Orphelin Gros", arr: 90_000, has_sante: true, siren: "123456789")
    account(name: "Orphelin Petit", arr: 60_000, has_sante: true)

    sign_in @admin
    get attribution_portefeuille_path
    assert_match "table=entreprises", @response.body
    assert_match "table=sans_am", @response.body
    assert_match "table=repartition", @response.body
    assert_match "table=roles", @response.body

    rows = export_csv(table: "entreprises", ent_upsell: "1")
    assert_equal [ "Compte", "Type", "AM", "Enjeu ARR (€)" ], rows.first.first(4)
    assert_equal [ [ "Sante Seule Bi", "Oui", "Prévoyance" ] ], rows.drop(1).map { |r| [ r[0], r[6], r[7] ] }
    assert_match(/attribution-entreprises-bi-am-.*\.csv/, @response.headers["Content-Disposition"])

    rows = export_csv(table: "entreprises", ent_sort: "nom", ent_dir: "asc", ent_size: 10, ent_page: 2)
    assert_equal [ "Double Bi", "Sante Seule Bi" ], rows.drop(1).map(&:first), "sorted as on screen, regardless of the page"

    rows = export_csv(table: "sans_am", sam_q: "gros")
    assert_equal [ [ "Orphelin Gros", "123456789" ] ], rows.drop(1).map { |r| r.first(2) }

    rows = export_csv(table: "repartition")
    assert_equal [ "AM Bi", "2", "11000.0" ], rows.drop(1).find { |r| r[0] == "AM Bi" }.values_at(0, 2, 6)
    assert_equal "Rôle", export_csv(table: "roles").first.first

    rows = export_csv(table: "entreprises", suivi: "csm")
    assert_equal "CSM", rows.first[2]
    assert_match(/attribution-entreprises-bi-csm-/, @response.headers["Content-Disposition"])

    get export_attribution_portefeuille_path(table: "inconnu")
    assert_response :not_found
  end

  test "the accounts followed are split by ARR bracket, on the AM and the CSM suivi alike" do
    account(am_email: "am-bi@sidecare.com", csm_email: "csm-bi@sidecare.com", arr: 4_999)
    account(am_email: "am-bi@sidecare.com", arr: 5_000)
    account(am_email: "am-bi@sidecare.com", arr: 20_000)
    account(am_email: "am-bi@sidecare.com", csm_email: "csm-bi@sidecare.com", arr: 20_001)
    account(arr: 50_000) # no AM: not followed

    sign_in @admin
    get attribution_portefeuille_path
    assert_response :success
    assert_equal [ [ 1, 25.0 ], [ 2, 50.0 ], [ 1, 25.0 ] ],
      @controller.instance_variable_get(:@tranches).map { |t| t.values_at(:comptes, :part) }
    assert_match "Comptes accompagnés par tranche d&#39;ARR", @response.body

    get attribution_portefeuille_path(suivi: "csm")
    assert_equal [ 1, 0, 1 ], @controller.instance_variable_get(:@tranches).map { |t| t[:comptes] }
  end

  test "AMs can't export" do
    sign_in @am
    get export_attribution_portefeuille_path(table: "entreprises")
    assert_redirected_to root_path
  end
end
