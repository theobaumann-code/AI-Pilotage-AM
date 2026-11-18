require "test_helper"

# "Onboarding en cours": the HubSpot deals handed to an AM, through their onboarding.
class OnboardingEnCoursTest < ActionDispatch::IntegrationTest
  setup do
    @am = User.create!(email: "am-onb@sidecare.com", name: "Claire AM", active: true, poste: User::POSTE_AM)
    @other = User.create!(email: "am2-onb@sidecare.com", name: "Paul AM", active: true, poste: User::POSTE_KAM)
    @admin = User.create!(email: "admin-onb@sidecare.com", name: "Admin Onb", admin: true, active: true)
    @reader = User.create!(email: "reader-onb@sidecare.com", name: "Lecteur Onb", reader: true, active: true)
    @mine = HubspotDealAssignment.create!(hubspot_deal_id: "12", deal_name: "Garage Beta", sales_name: "Marc Sales",
                                          deal_url: "https://app.hubspot.com/contacts/4242/record/0-3/12", user: @am, assigned_by: @admin)
    @theirs = HubspotDealAssignment.create!(hubspot_deal_id: "16", deal_name: "Pharmacie Epsilon", user: @other,
                                            onboarding_step: "Onboarding en cours")
  end

  def column(step)
    css_select(".kanban-column[data-step='#{step}'] .kanban-card strong").map { |n| n.text.strip }
  end

  test "an admin sees every AM's deals by onboarding step, with their sales and AM" do
    sign_in @admin
    get onboarding_en_cours_path
    assert_response :success
    assert_equal [ "Onboarding à faire", "Onboarding en cours", "Onboarding fait" ],
                 css_select(".kanban-column-title span:first-child").map { |n| n.text.strip }
    assert_equal [ "Garage Beta" ], column("Onboarding à faire")
    assert_equal [ "Pharmacie Epsilon" ], column("Onboarding en cours")
    assert_select ".onboarding-card-am", text: /Claire AM/
    assert_select ".onboarding-card-am", text: /Paul AM/
    assert_select ".onboarding-card-sales", text: /Sales : Marc Sales/
    assert_select ".onboarding-card-sales", text: /Sales : inconnu/
    assert_select "select[aria-label='AM de Pharmacie Epsilon'] option[selected]", text: "Paul AM"
    assert_select "a[href=?]", @mine.deal_url

    get onboarding_en_cours_path(ams: [ "Paul AM" ])
    assert_equal [], column("Onboarding à faire")
    get onboarding_en_cours_path(roles: [ "KAM" ])
    assert_equal [ [], [ "Pharmacie Epsilon" ] ], [ column("Onboarding à faire"), column("Onboarding en cours") ]
    get onboarding_en_cours_path(roles: [ "AM" ])
    assert_equal [ [ "Garage Beta" ], [] ], [ column("Onboarding à faire"), column("Onboarding en cours") ]
    get onboarding_en_cours_path(q: "garage")
    assert_equal [ "Garage Beta" ], column("Onboarding à faire")
  end

  test "an AM sees and moves only their own deals" do
    sign_in @am
    get onboarding_en_cours_path
    assert_equal [ "Garage Beta" ], column("Onboarding à faire")
    assert_equal [], column("Onboarding en cours")

    assert_select ".onboarding-check input[type=checkbox]:not([disabled])", count: 4
    assert_select "form[action=?]", reassign_onboarding_en_cours_path, count: 0
    post step_onboarding_en_cours_path, params: { assignment_id: @mine.id, step: "Onboarding en cours" }, as: :json
    assert_response :no_content
    assert_equal [ "Onboarding en cours", @am ], [ @mine.reload.onboarding_step, @mine.onboarding_by ]

    post step_onboarding_en_cours_path, params: { assignment_id: @theirs.id, step: "Onboarding fait" }, as: :json
    assert_response :unprocessable_entity
    assert_equal "Onboarding en cours", @theirs.reload.onboarding_step
    post step_onboarding_en_cours_path, params: { assignment_id: @mine.id, step: "N'importe quoi" }, as: :json
    assert_response :unprocessable_entity
  end

  test "a deal is only done once its four checks are ticked, and keeps them while done" do
    sign_in @am
    post step_onboarding_en_cours_path, params: { assignment_id: @mine.id, step: "Onboarding fait" }, as: :json
    assert_response :unprocessable_entity
    assert_match(/Cochez tous les points de contrôle/, response.parsed_body["error"])
    assert_equal "Onboarding à faire", @mine.reload.onboarding_step

    HubspotDealAssignment::CHECKS.each_key do |key|
      post check_onboarding_en_cours_path, params: { assignment_id: @mine.id, check: key, value: "1" }
      assert_redirected_to onboarding_en_cours_path
    end
    assert @mine.reload.checks_done?
    get onboarding_en_cours_path
    assert_select ".onboarding-checks .badge.ok", text: "4/4"

    post step_onboarding_en_cours_path, params: { assignment_id: @mine.id, step: "Onboarding fait" }, as: :json
    assert_response :no_content
    post check_onboarding_en_cours_path, params: { assignment_id: @mine.id, check: "check_bo", value: "0" }
    assert_match(/repassez-le d'abord/, flash[:alert])
    assert @mine.reload.check_bo

    post check_onboarding_en_cours_path, params: { assignment_id: @mine.id, check: "admin", value: "1" }
    assert_equal "Point de contrôle inconnu.", flash[:alert]
  end

  test "an admin hands a card to another AM, and the Sales PRO board's assignment follows" do
    sign_in @am
    post reassign_onboarding_en_cours_path, params: { assignment_id: @mine.id, user_id: @other.id }
    assert_equal @am, @mine.reload.user, "an AM can't hand their deal over"

    sign_in @admin
    get onboarding_en_cours_path
    assert_select "select[aria-label='AM de Garage Beta'] option[selected]", text: "Claire AM"
    post reassign_onboarding_en_cours_path, params: { assignment_id: @mine.id, user_id: @other.id }
    assert_equal [ @other, @admin ], [ @mine.reload.user, @mine.assigned_by ]
    assert_equal @other, HubspotDealAssignment.find_by!(hubspot_deal_id: "12").user
    post reassign_onboarding_en_cours_path, params: { assignment_id: @mine.id, user_id: @reader.id }
    assert_equal @other, @mine.reload.user, "only an assignable AM"

    sign_in @am
    get onboarding_en_cours_path
    assert_equal [], column("Onboarding à faire"), "no longer theirs"
  end

  test "shows the TAKT of the remaining onboardings and each card's deadline, without HubSpot too" do
    sign_in @am
    get onboarding_en_cours_path
    assert_response :success
    assert_select "#takt [role=alert]", text: /HubSpot non configurée/
    assert_select ".onboarding-due", text: /À faire avant le/
    assert_select ".takt-settings", count: 0

    board = Struct.new(:deals, :go_stage_ids, :signed_stage_ids)
                  .new([ Struct.new(:id, :stage_id, :close_date).new("99", "go", nil) ], [ "go" ], [])
    configured = HubspotClient.method(:configured?)
    load = SalesProBoard.method(:load)
    HubspotClient.define_singleton_method(:configured?) { true }
    SalesProBoard.define_singleton_method(:load) { |**| board }
    get onboarding_en_cours_path
    assert_select "#takt [role=alert]", count: 0
    assert_select ".takt-figure", text: /Restant à onboarder\s*1\s*1 GO client/
  ensure
    HubspotClient.define_singleton_method(:configured?, configured) if configured
    SalesProBoard.define_singleton_method(:load, load) if load
  end

  test "an admin sets the onboarding delay, the deadline and the start of the count" do
    sign_in @am
    patch settings_onboarding_en_cours_path, params: { onboarding_delay_days: 3 }
    assert_equal 10, AppSetting.instance.onboarding_delay_days

    sign_in @admin
    get onboarding_en_cours_path
    assert_select ".takt-settings input[name=onboarding_delay_days][value='10']"
    patch settings_onboarding_en_cours_path, params: { onboarding_delay_days: 5, onboarding_deadline: "2027-01-15",
                                                      onboarding_signed_since: "2026-10-01" }
    assert_redirected_to onboarding_en_cours_path
    setting = AppSetting.instance
    assert_equal [ 5, Date.new(2027, 1, 15), Date.new(2026, 10, 1) ],
                 [ setting.onboarding_delay_days, setting.onboarding_deadline, setting.onboarding_signed_since ]
    patch settings_onboarding_en_cours_path, params: { onboarding_delay_days: 0 }
    assert_equal 5, AppSetting.instance.reload.onboarding_delay_days
  end

  test "a lecteur sees every deal without moving any" do
    sign_in @reader
    get onboarding_en_cours_path
    assert_equal [ "Pharmacie Epsilon" ], column("Onboarding en cours")
    assert_select ".kanban-card[draggable]", count: 0
    post step_onboarding_en_cours_path, params: { assignment_id: @mine.id, step: "Onboarding fait" }, as: :json
    assert_equal "Onboarding à faire", @mine.reload.onboarding_step
  end

  test "a deal handed back to nobody leaves the board" do
    sign_in @admin
    post assign_pipeline_sales_pro_path, params: { deal_id: "12", user_id: "" }, as: :json
    get onboarding_en_cours_path
    assert_equal [], column("Onboarding à faire")
  end
end
