require "test_helper"

# "Coordination du paramétrage": every onboarding handed to an AM, soonest appointment first, then the oldest handed.
class CoordinationParametrageTest < ActionDispatch::IntegrationTest
  setup do
    @am = User.create!(email: "am-coord@sidecare.com", name: "Claire AM", active: true, poste: User::POSTE_AM)
    @other = User.create!(email: "kam-coord@sidecare.com", name: "Paul KAM", active: true, poste: User::POSTE_KAM)
    @csm = User.create!(email: "csm-coord@sidecare.com", name: "Chloé CSM", active: true, poste: User::POSTE_CSM, reader: true)
    @admin = User.create!(email: "admin-coord@sidecare.com", name: "Admin Coord", admin: true, active: true)
    card = ->(id, name, user, created, **attrs) do
      HubspotDealAssignment.create!(hubspot_deal_id: id, deal_name: name, user: user, created_at: created, **attrs)
    end
    card.call("1", "Sans rdv récent", @am, Time.zone.local(2026, 11, 20))
    card.call("2", "Sans rdv ancien", @other, Time.zone.local(2026, 10, 1))
    card.call("3", "Rdv lointain", @am, Time.zone.local(2026, 9, 1), date_rdv: Date.new(2026, 12, 15), csm: @csm,
              onboarding_step: "Onboarding en cours")
    card.call("4", "Rdv proche", @other, Time.zone.local(2026, 11, 25), date_rdv: Date.new(2026, 12, 1),
              onboarding_step: "Onboarding en cours")
  end

  def rows
    css_select("#onboardings-attribues tbody tr").map { |tr| tr.css("td").map { |td| td.text.squish } }
  end

  test "an admin sees every onboarding handed, by appointment then by date handed" do
    sign_in @admin
    get coordination_parametrage_path
    assert_response :success
    assert_select "a.app-nav-link.active", text: "Coordination du paramétrage"
    assert_equal [ "Rdv proche", "Rdv lointain", "Sans rdv ancien", "Sans rdv récent" ], rows.map(&:first)
    assert_equal [ "Rdv lointain", "Claire AM", "Chloé CSM", "Onboarding en cours", "01/09/2026", "15/12/2026" ], rows.second
    assert_equal [ "Sans rdv récent", "Claire AM", "—", "Onboarding à faire", "20/11/2026", "Non programmée" ], rows.last
  end

  test "an AM sees their own onboardings" do
    sign_in @am
    get coordination_parametrage_path
    assert_equal [ "Rdv lointain", "Sans rdv récent" ], rows.map(&:first)
  end

  test "the capacity tables sit in Attribution des onboarding" do
    sign_in @admin
    get capacite_onboarding_path
    assert_response :success
    assert_select "a.app-nav-link.active", text: "Attribution des onboarding"
    assert_select ".page-tab.active", text: /Capacité/
    assert_select "#onboardings-par-am, #capacite-am, #capacite-csm", count: 3

    get onboarding_en_cours_path
    assert_select "#onboardings-par-am, #capacite-am, #capacite-csm", count: 0
  end
end
