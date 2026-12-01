require "test_helper"
require_relative "../arr_et_primes_fixture"

# "ARR et primes": Analytics' "Détail par deal" table, with the date d'effet filter and the Responsable AM column.
class ArrEtPrimesPageTest < ActionDispatch::IntegrationTest
  FakeAnalytics = Struct.new(:payload, :forced) do
    def arr_stats(_year, force: false)
      self.forced = force
      payload
    end

    def health_tsa_rate
      0.1532
    end
  end

  setup do
    @am = User.create!(email: "am-arr@sidecare.com", name: "Am Arr", active: true)
    @admin = User.create!(email: "admin-arr@sidecare.com", name: "Admin Arr", admin: true, active: true)
    @analytics = FakeAnalytics.new(ArrEtPrimesFixture.payload)
    analytics = @analytics
    context = ArrEtPrimesFixture::CONTEXT
    # configured? is AnalyticsClient's own: kept to be put back, not removed, after the test.
    @configured = AnalyticsClient.method(:configured?)
    AnalyticsClient.define_singleton_method(:configured?) { true }
    AnalyticsClient.define_singleton_method(:new) { |**| analytics }
    reader = Object.new
    reader.define_singleton_method(:read) { |**| context }
    ArrDealContext.define_singleton_method(:new) { |**| reader }
  end

  teardown do
    AnalyticsClient.define_singleton_method(:configured?, @configured)
    AnalyticsClient.singleton_class.remove_method(:new)
    ArrDealContext.singleton_class.remove_method(:new)
  end

  def listed
    @controller.instance_variable_get(:@pager).records.map(&:name)
  end

  test "shows Analytics' deals with their Responsable AM and date d'effet" do
    sign_in @admin
    get arr_et_primes_path(salaries_count_min: "", annee: 2026)
    assert_response :success
    assert_equal [ "Groupe Alpha", "Jean TNS", "Sans Prix" ], listed, "sorted by retained ARR, the unestimable last"
    assert_select "th", text: /Responsable AM/
    assert_select "th", text: /Date d'effet/
    assert_select "td", text: "Claire AM"
    assert_select "td", text: "01/03/2026"
    assert_select "a[href=?]", "https://www.sidecare.com/administration/company_sets/10", text: "Groupe Alpha"
    assert_select "a[href=?]", "https://www.sidecare.com/administration/contrats-individuels/77"
    assert_no_match "Sources :", @response.body
    assert_select "th", text: /Taux d'affiliation/
    assert_select "th", { text: /factur/, count: 0 }, "no invoiced premiums or ARR columns"
    assert_select "td", text: /76,3%/ # Groupe Alpha: 61 affiliés / 80 visibles
    assert_select "th", text: /Taux de visibles/
    assert_select "td", text: /66,7%/ # Groupe Alpha: 80 visibles / 120 déclarés
    assert_select "th", { text: /Taux comm/i, count: 0 }, "no commission rate column"
    assert_select "a.app-nav-link.active", text: /Attribution des onboarding/
  end

  test "filters by taux d'affiliation and taux de visibles, in percent, from the top of the page" do
    sign_in @admin
    get arr_et_primes_path(salaries_count_min: "", annee: 2026)
    assert_select ".onboarding-filters input[name=affiliation_rate_min]"
    assert_select ".onboarding-filters input[name=visibility_rate_max]"

    get arr_et_primes_path(salaries_count_min: "", annee: 2026, affiliation_rate_min: "70", affiliation_rate_max: "80")
    assert_equal [ "Groupe Alpha" ], listed
    get arr_et_primes_path(salaries_count_min: "", annee: 2026, visibility_rate_min: "100")
    assert_equal [ "Jean TNS" ], listed
    get arr_et_primes_path(salaries_count_min: "", annee: 2026, visibility_rate_max: "70")
    assert_equal [ "Groupe Alpha", "Sans Prix" ], listed
  end

  test "shows the key figures of the deals shown" do
    sign_in @admin
    get arr_et_primes_path(salaries_count_min: "", annee: 2026)
    assert_select ".summary-cards#chiffres-cles .metric-card", 3, "the Vue globale cards"
    assert_select "#chiffres-cles .metric-card-title", text: "Comptes sans AM"
    assert_select "#chiffres-cles .metric-col-label", text: /ARR > 5,000 €/
    assert_select "#chiffres-cles .metric-card-title", text: "Comptes accompagnés"
    figures = @controller.instance_variable_get(:@key_figures)
    assert_equal 0, figures[:big_without_am]
    assert_equal 2, figures[:with_am], "Groupe Alpha and Sans Prix"
    assert_equal 2, figures[:accounts], "TNS aside"
    assert_in_delta 0.8, figures[:affiliation]["Santé"], 1e-9
    assert_select "#chiffres-cles .metric-col-value", text: "80.0%"
    assert_operator @response.body.index("onboarding-filters"), :<, @response.body.index("chiffres-cles"), "the filters come first"

    get arr_et_primes_path(salaries_count_min: "", annee: 2026, am: [ "Paul AM" ])
    assert_equal 1, @controller.instance_variable_get(:@key_figures)[:with_am], "they follow the filters"
  end

  test "filters by Responsable AM, Sans AM included" do
    sign_in @admin
    get arr_et_primes_path(salaries_count_min: "", annee: 2026, am: [ "Sans AM" ])
    assert_equal [ "Jean TNS" ], listed
    assert_select "input[type=checkbox][name='am[]'][value='Sans AM'][checked]"
    get arr_et_primes_path(salaries_count_min: "", annee: 2026, am: [ "Claire AM", "Sans AM" ])
    assert_equal [ "Groupe Alpha", "Jean TNS" ], listed
  end

  test "the date d'effet can be after, before or on a date" do
    sign_in @admin
    get arr_et_primes_path(salaries_count_min: "", annee: 2026, effet_mode: "apres", effet_du: "2026-06-01")
    assert_equal [ "Groupe Alpha", "Sans Prix" ], listed
    assert_select "select[name=effet_mode] option[selected][value=apres]"
    assert_select "input[name=effet_au]", 0

    get arr_et_primes_path(salaries_count_min: "", annee: 2026, effet_mode: "avant", effet_au: "2026-04-30")
    assert_equal [ "Groupe Alpha", "Jean TNS" ], listed
    assert_select "input[name=effet_du]", 0

    get arr_et_primes_path(salaries_count_min: "", annee: 2026, effet_mode: "avant", effet_du: "2026-04-30")
    assert_equal [ "Groupe Alpha", "Jean TNS" ], listed, "switching mode keeps the date picked"

    get arr_et_primes_path(salaries_count_min: "", annee: 2026, effet_mode: "le", effet_du: "2026-06-01")
    assert_equal [ "Sans Prix" ], listed
    assert_match "Contrats prenant effet du 01/06/2026 au 01/06/2026", @response.body
  end

  test "filters by date d'effet, team, search and numeric bounds" do
    sign_in @admin
    get arr_et_primes_path(salaries_count_min: "", annee: 2026, effet_du: "2026-06-01", effet_au: "2026-12-31")
    assert_equal [ "Groupe Alpha", "Sans Prix" ], listed
    assert_match "Contrats prenant effet du 01/06/2026 au 31/12/2026", @response.body

    get arr_et_primes_path(salaries_count_min: "", annee: 2026, equipe: "Inbound")
    assert_equal [ "Jean TNS" ], listed

    get arr_et_primes_path(salaries_count_min: "", annee: 2026, q: "paul")
    assert_equal [ "Sans Prix" ], listed

    get arr_et_primes_path(salaries_count_min: "", annee: 2026, arr_min: "200")
    assert_equal [ "Groupe Alpha" ], listed

    get arr_et_primes_path(salaries_count_min: "", annee: 2026, ap_sort: "am", ap_dir: "asc")
    assert_equal [ "Groupe Alpha", "Sans Prix", "Jean TNS" ], listed, "the deal without AM last"
  end

  test "exports the filtered deals with the Analytics columns, the AM and the date d'effet" do
    sign_in @admin
    get export_arr_et_primes_path(salaries_count_min: "", annee: 2026, base: "TTC", effet_au: "2026-04-30")
    assert_response :success
    rows = CSV.parse(response.body.delete_prefix("\xEF\xBB\xBF"), col_sep: ";")
    assert_equal [ "Commercial", "Responsable AM", "Deal" ], rows.first.first(3)
    assert_includes rows.first, "ARR TTC retenu"
    assert_equal [ [ "Anna Rossin", "Claire AM", "Groupe Alpha", "2026-03-01" ], [ "Bob Inbound", nil, "Jean TNS", "2026-04-01" ] ],
                 rows.drop(1).map { |r| r.values_at(0, 1, 2, 7) }
  end

  test "everyone reads the page and its export, but only administrators re-read Analytics" do
    kam = User.create!(email: "kam-arr@sidecare.com", name: "Kam Arr", role: "KAM", active: true)
    [ @am, kam ].each do |user|
      sign_in user
      get arr_et_primes_path(annee: 2026)
      assert_response :success
      assert_select "button", { text: /Relire Analytics/, count: 0 }
      get export_arr_et_primes_path(annee: 2026)
      assert_response :success
      post refresh_arr_et_primes_path(annee: 2026)
      assert_not @analytics.forced

      get pilotage_path
      assert_select "a.app-nav-link", { text: /Attribution des onboarding/, count: 1 }, "#{user.name} has a link to it"
    end

    sign_in @admin
    post refresh_arr_et_primes_path(annee: 2026)
    assert @analytics.forced
    assert_redirected_to arr_et_primes_path(annee: 2026)
  end

  test "keeps by default the groups with at least 20 employees declared, with the numeric filters always shown" do
    sign_in @admin
    get arr_et_primes_path(annee: 2026)
    assert_equal [ "Groupe Alpha" ], listed, "Jean TNS (1) and Sans Prix (5) are under 20 employees"
    assert_select "input[name=salaries_count_min][value='20']"
    assert_select "summary", { text: /Filtres numériques/, count: 0 }, "no dropdown to open"
    assert_select "input[name=arr_min]"
    assert_select "meta[name=turbo-refresh-scroll][content=preserve]"
    assert_select "th.sortable a[data-turbo-action=replace]"

    get export_arr_et_primes_path(annee: 2026)
    assert_equal [ "Groupe Alpha" ], CSV.parse(response.body.delete_prefix("\xEF\xBB\xBF"), col_sep: ";").drop(1).map { |r| r[2] }

    get arr_et_primes_path(annee: 2026, salaries_count_min: "")
    assert_equal [ "Groupe Alpha", "Jean TNS", "Sans Prix" ], listed, "an emptied field lifts the filter"
  end

  test "says what is missing when Analytics cannot be read" do
    AnalyticsClient.define_singleton_method(:configured?) { false }
    sign_in @admin
    get arr_et_primes_path
    assert_response :success
    assert_select "[role=alert]", text: /ANALYTICS_SERVICE_TOKEN/
  end
end
