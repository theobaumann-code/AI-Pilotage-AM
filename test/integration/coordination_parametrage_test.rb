require "test_helper"

# "Coordination du paramétrage": every onboarding handed to an AM, soonest appointment first, then the oldest handed,
# each column sortable, with the subscription of each product in the BO.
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

  teardown do
    BoSubscriptions.singleton_class.remove_method(:new) if BoSubscriptions.singleton_class.method_defined?(:new, false)
  end

  def rows
    css_select("#onboardings-attribues tbody tr").map { |tr| tr.css("td").first(7).map { |td| td.text.squish } }
  end

  def names = rows.map(&:first)

  # Both filters unchecked: every card, rather than the default pre-filter.
  ALL = { souscriptions: [ "" ], parametrages: [ "" ] }.freeze

  # Deal "3": one product signed and set up, one waiting and not set up; "4": all signed and set up; "2": a contract
  # not started nor set up; "1": none.
  def stub_subscriptions
    product = lambda do |risk, status, setting|
      BoSubscriptions::Product.new(risk: risk, name: "Offre #{risk}", college: "Cadres", status: status, setting: setting)
    end
    cards = { "1" => BoSubscriptions::Card.new([]),
              "2" => BoSubscriptions::Card.new([ product.call("Santé", BoSubscriptions::NOT_STARTED, BoSubscriptions::NOT_SET_UP) ]),
              "3" => BoSubscriptions::Card.new([ product.call("Prévoyance", BoSubscriptions::WAITING, BoSubscriptions::NOT_SET_UP),
                                                 product.call("Santé", BoSubscriptions::SIGNED, BoSubscriptions::SET_UP) ]),
              "4" => BoSubscriptions::Card.new([ product.call("Santé", BoSubscriptions::SIGNED, BoSubscriptions::SET_UP) ]) }
    fake = Object.new
    fake.define_singleton_method(:read) { |ids| cards.slice(*ids) }
    BoSubscriptions.define_singleton_method(:new) { |**| fake }
  end

  test "an admin sees every onboarding handed, by appointment then by date handed" do
    sign_in @admin
    get coordination_parametrage_path
    assert_response :success
    assert_select "a.app-nav-link.active", text: "Coordination du paramétrage"
    assert_equal [ "Rdv proche", "Rdv lointain", "Sans rdv ancien", "Sans rdv récent" ], names
    assert_equal [ "Rdv lointain", "Acquisition", "Claire AM", "Chloé CSM", "Onboarding en cours", "01/09/2026", "15/12/2026" ], rows.second
    assert_equal [ "Sans rdv récent", "Acquisition", "Claire AM", "—", "Onboarding à faire", "20/11/2026", "Non programmée" ], rows.last
    assert_select "[role=alert]", text: /Statuts de souscription et de paramétrage indisponibles/, message: "without the BI, the rest still shows"
  end

  test "every column sorts, a missing value last" do
    stub_subscriptions
    sign_in @admin
    get coordination_parametrage_path(**ALL, co_sort: "compte")
    assert_equal [ "Rdv lointain", "Rdv proche", "Sans rdv ancien", "Sans rdv récent" ], names
    get coordination_parametrage_path(**ALL, co_sort: "am", co_dir: "desc")
    assert_equal [ "Paul KAM", "Paul KAM", "Claire AM", "Claire AM" ], rows.map(&:third)
    get coordination_parametrage_path(**ALL, co_sort: "csm", co_dir: "desc")
    assert_equal "Rdv lointain", names.first
    get coordination_parametrage_path(**ALL, co_sort: "attribution")
    assert_equal [ "Rdv lointain", "Sans rdv ancien", "Sans rdv récent", "Rdv proche" ], names
    get coordination_parametrage_path(**ALL, co_sort: "rdv", co_dir: "desc")
    assert_equal [ "Rdv lointain", "Rdv proche" ], names.first(2), "no appointment stays last"
    get coordination_parametrage_path(**ALL, co_sort: "etape", co_dir: "desc")
    assert_equal [ "Onboarding en cours" ] * 2, rows.first(2).map { |r| r[4] }
    get coordination_parametrage_path(**ALL, co_sort: "souscription")
    assert_equal [ "Rdv proche", "Rdv lointain", "Sans rdv ancien", "Sans rdv récent" ], names
    assert_select "#onboardings-attribues th.sortable a", count: 8
  end

  test "each card lists its products with their subscription status" do
    stub_subscriptions
    sign_in @admin
    get coordination_parametrage_path(**ALL)
    assert_select "[role=alert]", count: 0
    assert_select "tr", text: /Rdv lointain/ do
      assert_select ".subscription-products summary .badge.warn", text: BoSubscriptions::WAITING
      assert_select ".subscription-products summary", text: /Voir les 2 produits Masquer \(1 signé · 1 en attente de signature\)/
      assert_select ".subscription-products li", text: /Prévoyance · Offre Prévoyance · Cadres\s*En attente de signature/
      assert_select ".subscription-products li", text: /Santé · Offre Santé · Cadres\s*Signé/
    end
    assert_select "tr", text: /Rdv proche/ do
      assert_select ".subscription-products summary .badge.ok", text: BoSubscriptions::SIGNED
    end
    assert_select "tr", text: /Sans rdv récent/ do
      assert_select ".badge.reader", text: BoSubscriptions::NOT_STARTED
      assert_select ".muted-count", text: "Aucun contrat interne"
    end
  end

  test "by default, subscriptions still to sign and set-ups under way" do
    stub_subscriptions
    sign_in @admin
    get coordination_parametrage_path
    assert_equal [ "Rdv lointain", "Sans rdv ancien", "Sans rdv récent" ], names
    assert_equal [ "Rdv proche", "Rdv lointain" ], css_select("#parametrage tbody tr td:first-child").map { |td| td.text.squish }
    assert_select "#onboardings-attribues input[type=checkbox][name='souscriptions[]'][checked]", count: 2
    assert_select "#parametrage input[type=checkbox][name='parametrages[]'][checked]", count: 2
    assert_select "#onboardings-attribues input[type=hidden][name='souscriptions[]'][value='']", count: 1
    assert_select "details.checklist-filter[open]", { count: 0 }, "a default filter stays closed on a first visit"

    get coordination_parametrage_path(**ALL)
    assert_equal 4, rows.size, "unchecking every box shows every card"
  end

  test "each table filters on its own status" do
    stub_subscriptions
    sign_in @admin
    get coordination_parametrage_path(souscriptions: [ BoSubscriptions::SIGNED, BoSubscriptions::WAITING ])
    assert_equal [ "Rdv proche", "Rdv lointain" ], names
    assert_equal 2, css_select("#parametrage tbody tr").size, "the other table keeps its default"
    assert_select "#onboardings-attribues input[type=checkbox][name='souscriptions[]'][checked]", count: 2

    get coordination_parametrage_path(parametrages: [ BoSubscriptions::NOT_SET_UP ])
    assert_equal [ "Sans rdv ancien", "Sans rdv récent" ], css_select("#parametrage tbody tr td:first-child").map { |td| td.text.squish }
    assert_equal 3, rows.size

    get coordination_parametrage_path(souscriptions: [ "Nope" ])
    assert_equal 4, rows.size, "an unknown status filters nothing"
  end

  test "the set-up table reads each product's Ops status" do
    stub_subscriptions
    sign_in @admin
    get coordination_parametrage_path(**ALL, pa_sort: "parametrage")
    assert_equal [ "Rdv proche", "Rdv lointain", "Sans rdv ancien", "Sans rdv récent" ],
                 css_select("#parametrage tbody tr td:first-child").map { |td| td.text.squish }
    assert_select "#parametrage tr", text: /Rdv lointain/ do
      assert_select "summary .badge.warn", text: BoSubscriptions::PARTLY_SET_UP
      assert_select "summary", text: /\(1 paramétré · 1 non paramétré\)/
      assert_select "li", text: /Prévoyance · Offre Prévoyance · Cadres\s*Non paramétré/
    end
    assert_select "#parametrage tr", text: /Sans rdv récent/ do
      assert_select ".badge.reader", text: BoSubscriptions::NOT_SET_UP
    end
  end

  test "a renew (Démarches de renouvellement) sits among the onboardings, dated by its mail" do
    stub_subscriptions
    acme = Company.create!(name: "Acme Renew", user: @am)
    ProduitDeal.create!(company: acme, produit: "Mutuelle", college: "Cadre", assureur: "AXA", arr: 1_000, taux: 0,
                        statut_renouvellement: "Nouveau contrat")
    NewContractOnboarding.create!(company: acme, step: "Signature en attente", mail_sent_on: Date.new(2026, 12, 10))
    later = Company.create!(name: "Sans mail", user: @other)
    ProduitDeal.create!(company: later, produit: "Mutuelle", college: "Cadre", assureur: "AXA", arr: 1_000, taux: 0,
                        statut_renouvellement: "Nouveau contrat")
    ignored = Company.create!(name: "Pas de nouveau contrat", user: @am)
    ProduitDeal.create!(company: ignored, produit: "Mutuelle", college: "Cadre", assureur: "AXA", arr: 1_000, taux: 0,
                        statut_renouvellement: "En cours")

    sign_in @admin
    get coordination_parametrage_path
    assert_equal [ "Acme Renew", "Rdv lointain" ], names.first(2), "a renew whatever the status filter"
    assert_equal [ "Acme Renew", "Renew", "Claire AM", "—", "Signature en attente", "—", "10/12/2026" ], rows.first
    assert_includes rows, [ "Sans mail", "Renew", "Paul KAM", "—", "Fichier Sales à créer", "—", "Mail non envoyé" ]
    assert_not_includes names, "Pas de nouveau contrat"
    assert_select "#onboardings-attribues tr", text: /Acme Renew/ do
      assert_select ".muted-count", text: /suivi dans Démarches de renouvellement/
    end
    get coordination_parametrage_path(**ALL, co_sort: "origine", co_dir: "desc")
    assert_equal [ "Renew", "Renew" ], rows.first(2).map(&:second)

    sign_in @am
    get coordination_parametrage_path
    assert_includes names, "Acme Renew"
    assert_not_includes names, "Sans mail"
  end

  test "an AM sees their own onboardings" do
    sign_in @am
    get coordination_parametrage_path
    assert_equal [ "Rdv lointain", "Sans rdv récent" ], names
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
