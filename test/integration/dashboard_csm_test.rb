require "test_helper"

class DashboardCsmTest < ActionDispatch::IntegrationTest
  class FakeClient
    def initialize(rows) = @rows = rows
    def query(_sql) = @rows
    # Two pages, as BigQuery returns a large result.
    def each_page(_sql)
      @rows.each_slice([ (@rows.size / 2.0).ceil, 1 ].max) { |page| yield page }
    end
  end

  setup do
    @admin = User.create!(email: "admin-csm@example.com", name: "Admin CSM", admin: true, active: true)
    @am = User.create!(email: "am-csm@example.com", name: "AM CSM", admin: false, active: true)
    today = Time.find_zone("Europe/Paris").today
    rows = []
    # Alice (Senior): 4 tickets received in March, 2 solved, one of them reopened, the other at first contact.
    4.times do |i|
      rows << event("Entrant", "2026-03-02", 100 + i, "Alice", "CSM Senior", organisation: "ACME", cause_racine: "affiliation",
                    entrant: true, premiere_reponse_ouvre_h: [ 0.5, 2.0, 5.0, 10.0 ][i])
    end
    rows << event("Sortant", "2026-07-03", 100, "Alice", "CSM Senior", organisation: "ACME", cause_racine: "affiliation", sortant: true,
                  avis_positif: true, avec_metriques: true, reouvert: true, nb_reponses: 3, resolution_ouvre_h: 15.0)
    rows << event("Sortant", "2026-07-04", 101, "Alice", "CSM Senior", organisation: "ACME", cause_racine: "affiliation", sortant: true,
                  avis_negatif: true, avec_metriques: true, fcr: true, nb_reponses: 1, resolution_ouvre_h: 7.5)
    # Bob (Junior): two tickets still in stock, one late (4 days untouched), one at risk (2 days); an internal one.
    rows << event("Entrant", "2026-04-01", 200, "Bob", "CSM Junior", organisation: "", status: "open", entrant: true, en_stock: true,
                  date_creation_stock: "2026-04-01", j_sans_maj_stock: 4, age_ouvres_stock: 12)
    rows << event("Entrant", "2026-04-02", 201, "Bob", "CSM Junior", organisation: "BETA", status: "pending", entrant: true, en_stock: true,
                  date_creation_stock: "2026-04-02", j_sans_maj_stock: 2, age_ouvres_stock: 1)
    rows << event("Entrant", "2026-04-03", 202, "Bob", "CSM Junior", organisation: "SideCare", client_interne: true, entrant: true)
    # A year earlier, for the evolutions.
    rows << event("Entrant", "2025-03-02", 300, "Alice", "CSM Senior", organisation: "ACME", entrant: true)
    CsmTicketStatsSync.new(client: FakeClient.new(rows)).sync!
    @dashboard = CsmDashboard.new(start_date: Date.new(2026, 1, 1), end_date: today.end_of_year)
  end

  test "overview figures follow the Looker definitions" do
    k = @dashboard.kpis
    assert_equal 7, k[:recus]
    assert_equal 2, k[:resolus]
    assert_equal 5, k[:variation_stock]
    assert_equal 2, k[:stock]
    assert_in_delta 1.5, k[:resolution_jours], 0.001 # (15 + 7.5) / 2 h / 7.5
    assert_in_delta 4.375, k[:premiere_reponse_heures], 0.001
    assert_in_delta 50 * 0.52, k[:taux_reouverture], 0.001
    assert_in_delta 50.0, k[:csat], 0.001
    assert_in_delta 600.0, @dashboard.evolution(:recus), 0.001 # 7 against 1 a year earlier
    march = @dashboard.monthly.find { |m| m[:month] == Date.new(2026, 3, 1) }
    assert_equal 4, march[:recus]
  end

  test "pilotage lists the stock, late and at-risk tickets" do
    assert_equal 1, @dashboard.late_count
    assert_equal 1, @dashboard.at_risk_count
    assert_in_delta 50.0, @dashboard.late_share, 0.001
    assert_equal [ 200, 201 ], @dashboard.stock_tickets.map(&:ticket_id)
    assert_equal [ 1, 0, 0, 1 ], @dashboard.stock_by_age.map { |t| t[:value] }
    assert_equal({ "Ouvert" => 1, "En attente" => 1 }, @dashboard.stock_by_status.to_h { |s| [ s[:statut], s[:value] ] })
  end

  test "productivity and quality by agent" do
    alice = @dashboard.activity_by_agent.find { |r| r[:agent] == "Alice" }
    assert_equal [ 4, 2 ], alice.values_at(:recus, :resolus)
    assert_in_delta 100.0, alice[:part], 0.001
    assert_equal [ { agent: "Bob", value: 2 } ], @dashboard.stock_by_agent

    q = @dashboard.quality
    assert_in_delta 50.0, q[:fcr], 0.001
    assert_in_delta 2.0, q[:reponses_par_ticket], 0.001
    assert_equal [ "Alice" ], @dashboard.quality_by_agent.map { |r| r[:agent] }
    assert_equal "affiliation", @dashboard.quality_by_motif.first[:motif]
  end

  test "the Agent filter lists only the agents of the period and teams" do
    assert_equal [ "Alice", "Bob" ], CsmDashboard.agent_options([], Date.new(2026, 1, 1)..Date.new(2026, 12, 31))
    assert_equal [ "Alice" ], CsmDashboard.agent_options([], Date.new(2025, 1, 1)..Date.new(2025, 12, 31))
    assert_equal [ "Bob" ], CsmDashboard.agent_options([ "CSM Junior" ], Date.new(2026, 1, 1)..Date.new(2026, 12, 31))
  end

  test "quality by agent starts in June 2026" do
    early = CsmDashboard.new(start_date: Date.new(2026, 1, 1), end_date: Date.new(2026, 5, 31))
    assert_empty early.quality_by_agent
  end

  test "first reply experience" do
    assert_equal [ 1, 1, 1, 1 ], @dashboard.first_reply_by_tranche.map { |t| t[:value] }
    assert_in_delta 3.5, @dashboard.first_reply_median, 0.001
    assert_in_delta 50.0, @dashboard.first_reply_under_4h, 0.001
  end

  test "client recap leaves out SideCare and tickets without client" do
    assert_equal [ "ACME", "BETA" ], @dashboard.by_client.map { |r| r[:client] }
    assert_equal [ { label: "affiliation", value: 4 } ], @dashboard.contact_motifs
    assert_equal [ "ACME", "BETA" ], CsmDashboard.client_options
  end

  test "every sub-page renders for every user with the filters in its links" do
    sign_in @am
    %i[show pilotage productivite qualite experience clients].each do |page|
      get url_for(controller: "/dashboard_csm", action: page, only_path: true, du: "2026-01-01", au: "2026-12-31", "agents[]": "Alice")
      assert_response :success, "#{page} should render"
      assert_select "h1", "Dashboard CSM"
      assert_select ".csm-subnav-link.active", 1
      assert_select ".csm-subnav-link[href*='agents%5B%5D=Alice']", 6
      assert_select ".app-nav-link.active", text: "Dashboard CSM"
      # Every KPI card explains its calculation; charts and tables don't carry the button.
      assert_equal css_select(".csm-kpi").size, css_select(".csm-kpi details.csm-kpi-calc").size
      assert_select ".csm-kpi-calc", css_select(".csm-kpi").size
    end
    assert_select "form[action='#{sync_dashboard_csm_path}']", count: 0
  end

  test "only an admin runs the sync" do
    sign_in @am
    post sync_dashboard_csm_path
    assert_equal 10, CsmTicketEvent.count

    sign_in @admin
    get dashboard_csm_path
    assert_select "form[action='#{sync_dashboard_csm_path}']"
  end

  test "an empty BigQuery answer keeps the existing rows" do
    assert_raises(BigQueryClient::QueryError) { CsmTicketStatsSync.new(client: FakeClient.new([])).sync! }
    assert_equal 10, CsmTicketEvent.count
  end

  private

  def event(evenement, jour, ticket_id, agent, equipe, **values)
    { "evenement" => evenement, "jour" => jour, "ticket_id" => ticket_id, "agent" => agent, "equipe" => equipe,
      "status" => evenement == "Sortant" ? "solved" : "open" }.merge(values.stringify_keys)
  end
end
