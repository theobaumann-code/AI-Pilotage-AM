require "test_helper"

# "Suivi de l'onboarding > Pipeline Sales PRO": HubSpot's deals by stage, and the AM each signed deal is handed to.
class PipelineSalesProTest < ActionDispatch::IntegrationTest
  Stage = HubspotClient::Stage
  PIPELINE = HubspotClient::Pipeline.new(id: "777", label: "Sales PRO", stages: [
    Stage.new(id: "rdv", label: "RDV", position: 1, closed: false, won: false),
    Stage.new(id: "go", label: "GO ! 🟢", position: 3, closed: false, won: false),
    Stage.new(id: "decisionmakerboughtin", label: "Attente décision client", position: 2, closed: false, won: false),
    Stage.new(id: "contractsent", label: "Résiliation Signée", position: 4, closed: false, won: false),
    Stage.new(id: "effectuee", label: "souscription effectuee", position: 5, closed: false, won: false),
    Stage.new(id: "2196576", label: "Souscriptions signées (renommée)", position: 6, closed: true, won: true),
    Stage.new(id: "lost", label: "Perdu", position: 7, closed: true, won: false)
  ])

  FakeHubspot = Struct.new(:calls, :asked_stages) do
    def pipeline(_label) = PIPELINE

    def deals(pipeline, closed_since:)
      self.calls += 1
      self.asked_stages = pipeline.stages.map(&:id)
      [ { "id" => "11", "dealname" => "Boulangerie Alpha", "dealstage" => "go", "amount" => "1200", "hubspot_owner_id" => "5",
          "createdate" => "2026-10-02T09:00:00Z" },
        { "id" => "12", "dealname" => "Garage Beta", "dealstage" => "2196576", "amount" => "3400.5", "hubspot_owner_id" => "6",
          "closedate" => "2026-11-10T15:00:00Z" },
        { "id" => "13", "dealname" => "Cabinet Gamma", "dealstage" => "lost", "closedate" => "2026-11-01T10:00:00Z" },
        { "id" => "14", "dealname" => "Ailleurs", "dealstage" => "autre-pipeline" },
        { "id" => "15", "dealname" => "Dentiste Delta", "dealstage" => "rdv" },
        { "id" => "16", "dealname" => "Pharmacie Epsilon", "dealstage" => "contractsent", "amount" => "800" } ]
    end

    def owners = { "5" => "Léa Sales", "6" => "Marc Sales" }
    def portal_id = 4242
  end

  setup do
    @am = User.create!(email: "am-hub@sidecare.com", name: "Claire AM", active: true, poste: User::POSTE_AM)
    @admin = User.create!(email: "admin-hub@sidecare.com", name: "Admin Hub", admin: true, active: true)
    @hubspot = FakeHubspot.new(0, nil)
    hubspot = @hubspot
    # The real configured? is a singleton method too: kept to be put back, not removed, for the tests that follow.
    @configured = HubspotClient.method(:configured?)
    HubspotClient.define_singleton_method(:configured?) { true }
    HubspotClient.define_singleton_method(:new) { |**| hubspot }
  end

  teardown do
    HubspotClient.define_singleton_method(:configured?, @configured)
    HubspotClient.singleton_class.remove_method(:new)
  end

  def card_names
    css_select(".sales-pro-card .sales-pro-card-name").map { |n| n.text.strip }
  end

  test "shows only the four followed stages, in their order, and the signed deals left to assign" do
    sign_in @admin
    get pipeline_sales_pro_path
    assert_response :success
    assert_select ".page-tab.active", text: /Pipeline Sales PRO/
    assert_equal [ "Attente décision client", "GO ! 🟢", "Résiliation Signée", "souscription effectuee", "Souscriptions signées (renommée)" ],
                 css_select(".kanban-column-title span:first-child").map { |n| n.text.strip }
    assert_equal %w[decisionmakerboughtin go contractsent effectuee 2196576], @hubspot.asked_stages, "the other stages' deals aren't even read"
    assert_equal [ "Boulangerie Alpha", "Pharmacie Epsilon", "Garage Beta" ], card_names, "other stages and pipelines left out"
    assert_select ".sales-pro-card.is-to-assign", count: 2
    assert_select ".sales-pro-alert", text: /2 deals signés à attribuer/
    assert_select "[role=alert]", count: 0
    assert_select "a[href=?]", "https://app.hubspot.com/contacts/4242/record/0-3/12", text: "Garage Beta"
    assert_select ".sales-pro-card-sales", text: /Marc Sales/
    assert_select ".sales-pro-card-sales.is-unknown", text: /Sales inconnu/
    assert_select "small", text: "Clôturé le 10/11/2026"
    assert_no_match(/€/, css_select("#pipeline-sales-pro, .sales-pro-alert").map(&:text).join, "no amount shown")

    get pipeline_sales_pro_path(etapes: [ "", "GO ! 🟢" ])
    assert_equal [ "Boulangerie Alpha" ], card_names
  end

  test "names the followed stages HubSpot lacks, and every stage it has when none is found" do
    stages = PIPELINE.stages.reject { |s| s.id == "go" }
    pipeline = HubspotClient::Pipeline.new(id: "777", label: "Sales PRO", stages: stages)
    @hubspot.define_singleton_method(:pipeline) { |_label| pipeline }
    sign_in @admin
    get pipeline_sales_pro_path
    assert_select "[role=alert]", text: /introuvable dans HubSpot : « GO »/

    only_rdv = HubspotClient::Pipeline.new(id: "777", label: "Sales PRO", stages: stages.first(1))
    @hubspot.define_singleton_method(:pipeline) { |_label| only_rdv }
    get pipeline_sales_pro_path
    assert_select "[role=alert]", text: /Aucune des étapes suivies.*(étapes : RDV)/
  end

  test "hands a deal to an AM in JSON, then takes it back" do
    sign_in @admin
    url = "https://app.hubspot.com/contacts/4242/record/0-3/12"
    post assign_pipeline_sales_pro_path, params: { deal_id: "12", deal_name: "Garage Beta", sales_name: "Marc Sales", deal_url: url,
                                                   user_id: @am.id }, as: :json
    assert_response :no_content
    assignment = HubspotDealAssignment.find_by!(hubspot_deal_id: "12")
    assert_equal [ @am, @admin, "Garage Beta", "Marc Sales", url, "Onboarding à faire" ],
                 [ assignment.user, assignment.assigned_by, assignment.deal_name, assignment.sales_name, assignment.deal_url,
                   assignment.onboarding_step ]
    post assign_pipeline_sales_pro_path, params: { deal_id: "12", deal_url: "javascript:alert(1)", user_id: @am.id }, as: :json
    assert_equal url, assignment.reload.deal_url, "only a HubSpot link is kept"

    get pipeline_sales_pro_path
    assert_equal [ "Boulangerie Alpha", "Pharmacie Epsilon" ], card_names, "by default, only the deals without an AM"
    get pipeline_sales_pro_path(am: [ "" ])
    assert_select ".sales-pro-card.is-to-assign", count: 1
    assert_select "select[aria-label='AM de Garage Beta'] option[selected]", text: "Claire AM"
    get pipeline_sales_pro_path(am: [ "Claire AM" ])
    assert_equal [ "Garage Beta" ], card_names
    get pipeline_sales_pro_path(am: [ SalesProBoard::NO_AM ])
    assert_equal [ "Boulangerie Alpha", "Pharmacie Epsilon" ], card_names

    post assign_pipeline_sales_pro_path, params: { deal_id: "12", user_id: "" }, as: :json
    assert_response :no_content
    assert_not HubspotDealAssignment.exists?(hubspot_deal_id: "12")
  end

  test "excludes a deal, filters on the exclusion (not excluded by default), then reinstates it" do
    sign_in @admin
    get pipeline_sales_pro_path
    assert_select "select[name=exclusion] option[selected]", text: "Non exclues"
    assert_select ".sales-pro-alert", text: /2 deals signés à attribuer/

    post exclude_pipeline_sales_pro_path, params: { deal_id: "16", deal_name: "Pharmacie Epsilon" }
    assert_redirected_to pipeline_sales_pro_path
    exclusion = HubspotDealExclusion.find_by!(hubspot_deal_id: "16")
    assert_equal [ "Pharmacie Epsilon", @admin ], [ exclusion.deal_name, exclusion.excluded_by ]
    post exclude_pipeline_sales_pro_path, params: { deal_id: "abc" }
    assert_equal 1, HubspotDealExclusion.count

    get pipeline_sales_pro_path
    assert_equal [ "Boulangerie Alpha", "Garage Beta" ], card_names, "the excluded deal is hidden by default"
    assert_select ".sales-pro-alert", text: /1 deal signé à attribuer/
    get pipeline_sales_pro_path(exclusion: "exclues")
    assert_equal [ "Pharmacie Epsilon" ], card_names
    assert_select ".sales-pro-card.is-excluded", count: 1
    assert_select ".sales-pro-card.is-to-assign", count: 0 # an excluded deal is no longer to assign
    assert_select ".sales-pro-excluded", text: /Exclu par Admin Hub/
    get pipeline_sales_pro_path(exclusion: "toutes")
    assert_equal [ "Boulangerie Alpha", "Pharmacie Epsilon", "Garage Beta" ], card_names

    post reinstate_pipeline_sales_pro_path, params: { deal_id: "16" }
    assert_predicate exclusion.reload, :reinstated?, "the last decision by hand is kept"
    get pipeline_sales_pro_path
    assert_equal [ "Boulangerie Alpha", "Pharmacie Epsilon", "Garage Beta" ], card_names
    assert_select ".sales-pro-reinstated", text: /Réintégré par Admin Hub le/
    assert_select "button[aria-label='Exclure Pharmacie Epsilon']", { count: 1 }, "excluded again from there"

    sign_in @am
    post exclude_pipeline_sales_pro_path, params: { deal_id: "16" }
    assert_predicate exclusion.reload, :reinstated?, "admins only"
  end

  test "can't exclude a deal already handed to an AM" do
    sign_in @admin
    HubspotDealAssignment.create!(hubspot_deal_id: "12", deal_name: "Garage Beta", user: @am, assigned_by: @admin)
    get pipeline_sales_pro_path(am: [ "" ])
    assert_select "button[aria-label='Exclure Garage Beta']", count: 0
    assert_select "button[aria-label='Exclure Pharmacie Epsilon']", count: 1

    post exclude_pipeline_sales_pro_path, params: { deal_id: "12", deal_name: "Garage Beta" }
    assert_redirected_to pipeline_sales_pro_path
    assert_equal "Garage Beta est attribué à Claire AM : retirez-lui avant de l'exclure.", flash[:alert]
    assert_not HubspotDealExclusion.exists?(hubspot_deal_id: "12")
  end

  test "reads each deal's estimated ARR on HubSpot and excludes on its own those under their threshold" do
    @hubspot.define_singleton_method(:deals) do |_pipeline, closed_since:|
      [ { "id" => "21", "dealname" => "Mutuelle Seule", "dealstage" => "go", "arr_total" => "3500", "arr_sante" => "3500", "arr_prevoyance" => "0" },
        { "id" => "22", "dealname" => "Petit Mixte", "dealstage" => "go", "arr_total" => "4700", "arr_sante" => "3000", "arr_prevoyance" => "1700" },
        { "id" => "23", "dealname" => "Prévoyance Mini", "dealstage" => "2196576", "closedate" => "2026-11-10T15:00:00Z",
          "arr_total" => "2900", "arr_sante" => "0", "arr_prevoyance" => "2900" },
        { "id" => "24", "dealname" => "Gros Compte", "dealstage" => "2196576", "closedate" => "2026-11-12T15:00:00Z",
          "arr_total" => "12000", "arr_sante" => "8000", "arr_prevoyance" => "4000" },
        { "id" => "25", "dealname" => "Sans Estimation", "dealstage" => "contractsent", "arr_total" => nil } ]
    end
    sign_in @admin
    get pipeline_sales_pro_path
    assert_equal [ "Gros Compte", "Mutuelle Seule", "Sans Estimation" ], card_names.sort,
                 "under 4 800 €, or 3 000 € with a single risk, a deal is excluded; one not estimated is kept"
    assert_select ".sales-pro-alert", text: /2 deals signés à attribuer/
    assert_select ".sales-pro-arr", text: /ARR estimé 12 000 € \(Santé 8 000 € · Prévoyance 4 000 €\)/
    assert_select ".sales-pro-arr", text: /ARR estimé 3 500 € \(Santé seule\)/
    assert_select ".sales-pro-arr.is-unknown", text: /ARR non estimé/

    get pipeline_sales_pro_path(exclusion: "exclues")
    assert_equal [ "Petit Mixte", "Prévoyance Mini" ], card_names.sort
    assert_select ".sales-pro-card.is-to-assign", count: 0
    assert_select ".sales-pro-excluded", text: /Exclu automatiquement : ARR estimé sous 4 800 €\s*\z/
    assert_select ".sales-pro-excluded", text: /Exclu automatiquement : ARR estimé sous 3 000 € \(un seul risque\)/
    assert_select "button[aria-label='Réintégrer Petit Mixte']", count: 1

    # A reinstatement by hand overrides the estimate: kept, until excluded by hand again.
    post reinstate_pipeline_sales_pro_path, params: { deal_id: "22", deal_name: "Petit Mixte" }
    get pipeline_sales_pro_path
    assert_equal [ "Gros Compte", "Mutuelle Seule", "Petit Mixte", "Sans Estimation" ], card_names.sort
    assert_select ".sales-pro-reinstated", text: /Réintégré par Admin Hub le .* malgré un ARR estimé sous 4 800 €/
    post exclude_pipeline_sales_pro_path, params: { deal_id: "22" }
    get pipeline_sales_pro_path(exclusion: "exclues")
    assert_select ".sales-pro-excluded", text: /Exclu par Admin Hub le/
    post reinstate_pipeline_sales_pro_path, params: { deal_id: "abc" }
    assert_equal 1, HubspotDealExclusion.count

    # Handed to an AM, a deal under its threshold is kept: its onboarding has started.
    HubspotDealAssignment.create!(hubspot_deal_id: "23", deal_name: "Prévoyance Mini", user: @am, assigned_by: @admin)
    get pipeline_sales_pro_path(exclusion: "exclues", am: [ "" ])
    assert_equal [ "Petit Mixte" ], card_names
    get pipeline_sales_pro_path(am: [ "Claire AM" ])
    assert_equal [ "Prévoyance Mini" ], card_names
  end

  test "a non admin reads the board, with each deal's AM, but can neither assign, exclude nor re-read HubSpot" do
    sign_in @admin
    post assign_pipeline_sales_pro_path, params: { deal_id: "12", deal_name: "Garage Beta", user_id: @am.id }, as: :json
    assert_response :no_content

    sign_in @am
    get pipeline_sales_pro_path(am: [ "" ])
    assert_response :success
    assert_select "a.app-nav-link.active", text: /Attribution des onboarding/
    assert_select "form.sales-pro-assign", count: 0
    assert_select "select[name=user_id]", count: 0
    assert_select ".sales-pro-card", text: /Claire AM/
    assert_select "button", { text: /Exclure|Réintégrer|Relire HubSpot/, count: 0 }
    assert_match(/Consultation seule/, response.body)

    post exclude_pipeline_sales_pro_path, params: { deal_id: "12", deal_name: "Garage Beta" }
    assert_equal 0, HubspotDealExclusion.count
    post assign_pipeline_sales_pro_path, params: { deal_id: "12", user_id: "" }
    assert_equal 1, HubspotDealAssignment.count
  end

  test "refuses an unknown AM or deal, and keeps the changes from non admins" do
    sign_in @admin
    post assign_pipeline_sales_pro_path, params: { deal_id: "12", user_id: 0 }, as: :json
    assert_response :unprocessable_entity
    post assign_pipeline_sales_pro_path, params: { deal_id: "abc", user_id: @am.id }, as: :json
    assert_response :unprocessable_entity
    post assign_pipeline_sales_pro_path, params: { deal_id: "12", user_id: @admin.id }, as: :json
    assert_response :unprocessable_entity, "never someone without a role"
    assert_equal 0, HubspotDealAssignment.count
    roleless = User.create!(email: "sans-role-hub@sidecare.com", name: "Sans Rôle", active: true, role: nil)
    assert_nil roleless.poste
    assignment = HubspotDealAssignment.new(hubspot_deal_id: "77", user: roleless)
    assert_not assignment.valid?
    assert_match(/n'a pas de rôle/, assignment.errors.full_messages.to_sentence)

    sign_in @am
    post assign_pipeline_sales_pro_path, params: { deal_id: "12", user_id: @am.id }
    assert_equal 0, HubspotDealAssignment.count
  end

  test "says so when HubSpot isn't configured, and keeps the Détail par deal tab" do
    HubspotClient.define_singleton_method(:configured?) { false }
    sign_in @admin
    get pipeline_sales_pro_path
    assert_select "[role=alert]", text: /HUBSPOT_PRIVATE_APP_TOKEN/
    assert_select ".page-tab[href=?]", arr_et_primes_path, text: /Détail par deal/
  end
end
