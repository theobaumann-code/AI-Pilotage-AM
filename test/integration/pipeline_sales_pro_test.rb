require "test_helper"

# "Suivi de l'onboarding > Pipeline Sales PRO": HubSpot's deals by stage, and the AM each signed deal is handed to.
class PipelineSalesProTest < ActionDispatch::IntegrationTest
  Stage = HubspotClient::Stage
  PIPELINE = HubspotClient::Pipeline.new(id: "777", label: "Sales PRO", stages: [
    Stage.new(id: "rdv", label: "RDV", position: 1, closed: false, won: false),
    Stage.new(id: "go", label: "Go client", position: 2, closed: false, won: false),
    Stage.new(id: "won", label: "Signé", position: 3, closed: true, won: true),
    Stage.new(id: "lost", label: "Perdu", position: 4, closed: true, won: false)
  ])

  FakeHubspot = Struct.new(:calls) do
    def pipeline(_label) = PIPELINE

    def deals(_pipeline, closed_since:)
      self.calls += 1
      [ { "id" => "11", "dealname" => "Boulangerie Alpha", "dealstage" => "go", "amount" => "1200", "hubspot_owner_id" => "5",
          "createdate" => "2026-10-02T09:00:00Z" },
        { "id" => "12", "dealname" => "Garage Beta", "dealstage" => "won", "amount" => "3400.5", "hubspot_owner_id" => "6",
          "closedate" => "2026-11-10T15:00:00Z" },
        { "id" => "13", "dealname" => "Cabinet Gamma", "dealstage" => "lost", "closedate" => "2026-11-01T10:00:00Z" },
        { "id" => "14", "dealname" => "Ailleurs", "dealstage" => "autre-pipeline" } ]
    end

    def owners = { "5" => "Léa Sales", "6" => "Marc Sales" }
    def portal_id = 4242
  end

  setup do
    @am = User.create!(email: "am-hub@sidecare.com", name: "Claire AM", active: true, poste: User::POSTE_AM)
    @admin = User.create!(email: "admin-hub@sidecare.com", name: "Admin Hub", admin: true, active: true)
    @hubspot = FakeHubspot.new(0)
    hubspot = @hubspot
    HubspotClient.define_singleton_method(:configured?) { true }
    HubspotClient.define_singleton_method(:new) { |**| hubspot }
  end

  teardown do
    HubspotClient.singleton_class.remove_method(:configured?)
    HubspotClient.singleton_class.remove_method(:new)
  end

  def card_names
    css_select(".sales-pro-card .sales-pro-card-name").map { |n| n.text.strip }
  end

  test "shows one column per stage, the lost deals hidden by default, and the signed deals left to assign" do
    sign_in @admin
    get pipeline_sales_pro_path
    assert_response :success
    assert_select ".page-tab.active", text: /Pipeline Sales PRO/
    assert_select ".kanban-column-title span:first-child", count: 3
    assert_equal [ "Boulangerie Alpha", "Garage Beta" ], card_names, "lost and other pipelines' deals left out"
    assert_select ".sales-pro-card.is-to-assign", count: 1
    assert_select ".sales-pro-alert", text: /1 deal signé à attribuer/
    assert_select "a[href=?]", "https://app.hubspot.com/contacts/4242/record/0-3/12", text: "Garage Beta"
    assert_select "small", text: /Sales : Marc Sales · Clôturé le 10\/11\/2026/

    get pipeline_sales_pro_path(etapes: [ "", "Perdu" ])
    assert_equal [ "Cabinet Gamma" ], card_names
  end

  test "hands a deal to an AM in JSON, then takes it back" do
    sign_in @admin
    post assign_pipeline_sales_pro_path, params: { deal_id: "12", deal_name: "Garage Beta", user_id: @am.id }, as: :json
    assert_response :no_content
    assignment = HubspotDealAssignment.find_by!(hubspot_deal_id: "12")
    assert_equal [ @am, @admin, "Garage Beta" ], [ assignment.user, assignment.assigned_by, assignment.deal_name ]

    get pipeline_sales_pro_path
    assert_select ".sales-pro-card.is-to-assign", count: 0
    assert_select "select[aria-label='AM de Garage Beta'] option[selected]", text: "Claire AM"
    get pipeline_sales_pro_path(am: [ "Claire AM" ])
    assert_equal [ "Garage Beta" ], card_names
    get pipeline_sales_pro_path(am: [ SalesProBoard::NO_AM ])
    assert_equal [ "Boulangerie Alpha" ], card_names

    post assign_pipeline_sales_pro_path, params: { deal_id: "12", user_id: "" }, as: :json
    assert_response :no_content
    assert_not HubspotDealAssignment.exists?(hubspot_deal_id: "12")
  end

  test "refuses an unknown AM or deal, and keeps the page from non admins" do
    sign_in @admin
    post assign_pipeline_sales_pro_path, params: { deal_id: "12", user_id: 0 }, as: :json
    assert_response :unprocessable_entity
    post assign_pipeline_sales_pro_path, params: { deal_id: "abc", user_id: @am.id }, as: :json
    assert_response :unprocessable_entity
    assert_equal 0, HubspotDealAssignment.count

    sign_in @am
    get pipeline_sales_pro_path
    assert_response :redirect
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
