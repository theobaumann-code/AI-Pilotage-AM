require "test_helper"

# "Onboarding en cours": the HubSpot deals handed to an AM, through their onboarding.
class OnboardingEnCoursTest < ActionDispatch::IntegrationTest
  setup do
    @am = User.create!(email: "am-onb@sidecare.com", name: "Claire AM", active: true, poste: User::POSTE_AM)
    @other = User.create!(email: "am2-onb@sidecare.com", name: "Paul AM", active: true, poste: User::POSTE_AM)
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
    assert_select ".sales-pro-card-sales", text: /Marc Sales/
    assert_select ".sales-pro-card-sales.is-unknown", text: /Sales inconnu/
    assert_select ".kanban-card-am", text: /Paul AM/
    assert_select "a[href=?]", @mine.deal_url

    get onboarding_en_cours_path(ams: [ "Paul AM" ])
    assert_equal [], column("Onboarding à faire")
    get onboarding_en_cours_path(q: "garage")
    assert_equal [ "Garage Beta" ], column("Onboarding à faire")
  end

  test "an AM sees and moves only their own deals" do
    sign_in @am
    get onboarding_en_cours_path
    assert_equal [ "Garage Beta" ], column("Onboarding à faire")
    assert_equal [], column("Onboarding en cours")

    post step_onboarding_en_cours_path, params: { assignment_id: @mine.id, step: "Onboarding fait" }, as: :json
    assert_response :no_content
    assert_equal [ "Onboarding fait", @am ], [ @mine.reload.onboarding_step, @mine.onboarding_by ]

    post step_onboarding_en_cours_path, params: { assignment_id: @theirs.id, step: "Onboarding fait" }, as: :json
    assert_response :unprocessable_entity
    assert_equal "Onboarding en cours", @theirs.reload.onboarding_step
    post step_onboarding_en_cours_path, params: { assignment_id: @mine.id, step: "N'importe quoi" }, as: :json
    assert_response :unprocessable_entity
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
