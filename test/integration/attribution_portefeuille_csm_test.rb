require "test_helper"

# "Attribution portefeuille" and its projection on the CSM side (?suivi=csm): each account's CSM in the BO, counted,
# capped and projected apart from its AM.
class AttributionPortefeuilleCsmTest < ActionDispatch::IntegrationTest
  setup do
    @admin = User.create!(email: "admin-csm@example.com", name: "Admin Csm", admin: true, active: true)
    @am = User.create!(email: "am-csm@sidecare.com", name: "AM Csm", active: true)
    @claire = User.create!(email: "claire@sidecare.com", name: "Claire", active: true, role: "CSM")
    @david = User.create!(email: "david@sidecare.com", name: "David", active: true, role: "CSM")
    @n = 0
    @c1 = account(am_email: "am-csm@sidecare.com", csm_email: "claire@sidecare.com", arr: 10_000)
    @c2 = account(am_email: "am-csm@sidecare.com", csm_email: "claire@sidecare.com", arr: 4_000)
    @d1 = account(csm_email: "david@sidecare.com", arr: 6_000)
    @hors = account(csm_email: "ancienne@sidecare.com", csm_name: "Ancienne CSM", arr: 3_000)
    @free = account(am_email: "am-csm@sidecare.com", arr: 8_000, has_sante: true, has_standard_sante: true)
    sign_in @admin
  end

  def account(**attrs)
    @n += 1
    BiAccount.create!({ kind: "set", bi_id: @n, name: "Compte Csm #{@n}", contracts_count: 1, synced_at: Time.current }.merge(attrs))
  end

  def key(account)
    "#{account.kind}:#{account.bi_id}"
  end

  def attribution_rows(suivi)
    get attribution_portefeuille_path(suivi: suivi)
    assert_response :success
    @controller.instance_variable_get(:@rows).index_by { |r| r[:name] }
  end

  def projection(suivi)
    get projection_portefeuille_path(suivi: suivi)
    assert_response :success
    @controller.instance_variable_get(:@projection)
  end

  def owner_of(account, suivi)
    p = projection(suivi)
    p.label(p.entries.find { |e| e.account.id == account.id }.key)
  end

  test "a CSM comes in as a lecteur by default, is never anyone's AM, and keeps that access when the role changes" do
    assert_equal [ :csm, "CSM", "CSM" ], [ @claire.role, @claire.role_label, @claire.poste ]
    assert @claire.reader?
    assert @claire.read_only?
    assert_not_includes User.assignable, @claire
    assert_equal 50, PortfolioSuivi.new("csm").account_limit(@claire.role)

    @claire.update!(role: "AM")
    assert_equal [ :am_small, "AM Small Market", true ], [ @claire.role, @claire.poste, @claire.reader? ], "the role changes, the access does not"
  end

  test "the CSM view counts each account under its BO CSM; the AM view is unchanged" do
    csm = attribution_rows("csm")
    assert_equal [ 2, 14_000.0, "CSM" ], [ csm["Claire"][:comptes], csm["Claire"][:arr], csm["Claire"][:role] ]
    assert_equal 1, csm["David"][:comptes]
    assert_equal [ 1, "Hors outil" ], [ csm["Ancienne CSM"][:comptes], csm["Ancienne CSM"][:role] ]
    assert_equal [ 0, 20, "AM Small Market" ], [ csm["AM Csm"][:comptes], csm["AM Csm"][:limit], csm["AM Csm"][:role] ],
                 "every AM is also a CSM by default, with a small CSM ceiling"
    assert_equal [ 50, 50 ], [ csm["Claire"][:limit], csm["Ancienne CSM"][:limit] ]
    assert_equal 23_000.0, @controller.instance_variable_get(:@totals)[:arr]
    assert_equal [ "Compte Csm 5" ], @controller.instance_variable_get(:@sam_pager).records.map(&:name), "the account without CSM is to assign"
    assert_match "Comptes suivis par un CSM", @response.body
    assert_match "Comptes sans CSM", @response.body
    assert_match "Portefeuilles CSM", @response.body

    am = attribution_rows("am")
    assert_equal [ 3, 22_000.0 ], [ am["AM Csm"][:comptes], am["AM Csm"][:arr] ]
    assert_not am.key?("Claire"), "a CSM is not in the AM portfolios"
  end

  test "CSM ceilings: 50 for a CSM, 20 for an AM, 8 for a team lead, 4 for the Head of CSM; a KAM is never CSM" do
    csm = PortfolioSuivi.new("csm")
    tl_am = User.create!(email: "tlam-csm@sidecare.com", name: "TL AM Csm", active: true, role: "TL AM")
    tl_cc = User.create!(email: "tlcc-csm@sidecare.com", name: "TL CC Csm", active: true, role: "TL Customer Care")
    head = User.create!(email: "head-csm@sidecare.com", name: "Head Csm", active: true, role: "Head of CSM")
    kam = User.create!(email: "kam-csm@sidecare.com", name: "KAM Csm", active: true, role: "KAM")
    assert_equal [ 50, 20, 0, 8, 8, 4 ], [ @claire, @am, kam, tl_am, tl_cc, head ].map { |u| csm.account_limit(u.role) }
    assert_equal [ 54, 35, 9, 24, 4 ], [ @am, kam, tl_am, tl_cc, head ].map(&:account_limit), "the AM side keeps its ceilings"

    rows = attribution_rows("csm")
    assert_equal [ 8, 4 ], [ rows["TL AM Csm"][:limit], rows["Head Csm"][:limit] ]
    assert_not rows.key?("Admin Csm"), "a plain admin is no CSM"
    assert_not rows.key?("KAM Csm"), "a KAM is never CSM"

    account(csm_email: "kam-csm@sidecare.com", arr: 1_000)
    kam_row = attribution_rows("csm")["KAM Csm"]
    assert_equal [ 1, 0, true ], kam_row.values_at(:comptes, :limit, :over), "a KAM the BO names as CSM shows up, over their ceiling"
    assert_equal({ "CSM" => 50, "AM Senior" => 20, "TL AM" => 8 }, [ "CSM", "AM Senior", "TL AM" ].to_h { |r| [ r, Projection::Recruit.new(suivi: "csm", role: r).account_limit ] })
  end

  test "the raw view ignores the CSM switch" do
    get attribution_portefeuille_path(vue: "brut", suivi: "csm")
    assert_response :success
    assert_equal "am", @controller.instance_variable_get(:@suivi).key
    assert_no_match "Portefeuilles CSM", @response.body
  end

  test "the CSM projection moves an account's CSM without touching its AM, and keeps the suivi across actions" do
    post bulk_projection_portefeuille_path, params: { suivi: "csm", bulk_action: "assign", keys: [ key(@c1) ], target: "user:#{@david.id}", table: "comptes" }
    assert_redirected_to projection_portefeuille_path(suivi: "csm", anchor: "comptes")
    assert_equal "David", owner_of(@c1, "csm")
    assert_equal "AM Csm", owner_of(@c1, "am"), "the AM projection doesn't see the CSM move"
    assert_equal [ "csm" ], Projection::Move.pluck(:suivi)
    assert_equal "Sans CSM", owner_of(@free, "csm")

    post bulk_projection_portefeuille_path, params: { suivi: "am", bulk_action: "drop", keys: [ key(@c1) ], table: "comptes" }
    assert_equal "Non accompagné", owner_of(@c1, "am")
    assert_equal "David", owner_of(@c1, "csm"), "one account can carry a move on each side"
  end

  test "departures, recruits and teams belong to one side, and reset only clears that side" do
    post toggle_departure_projection_portefeuille_path(user_id: @claire.id, suivi: "csm")
    assert_equal "À réattribuer", owner_of(@c1, "csm")
    post toggle_departure_projection_portefeuille_path(user_id: @am.id, suivi: "am")
    post recruits_projection_portefeuille_path(suivi: "csm"), params: { name: "Recrue CSM 1", role: "CSM" }
    post teams_projection_portefeuille_path(suivi: "csm"), params: { name: "CSM Juniors" }
    post teams_projection_portefeuille_path(suivi: "am"), params: { name: "CSM Juniors" }

    recruit = Projection::Recruit.sole
    assert_equal [ "csm", 50 ], [ recruit.suivi, recruit.account_limit ]
    assert_equal 2, Projection::Team.count, "the same team name can exist on each side"
    holders = projection("csm").holders.map(&:name)
    assert_includes holders, "Recrue CSM 1"
    assert_not_includes projection("am").holders.map(&:name), "Recrue CSM 1"

    post recruits_projection_portefeuille_path(suivi: "csm"), params: { name: "Mauvais rôle", role: "KAM" }
    assert_match "Role", flash[:alert].to_s
    assert_equal 1, Projection::Recruit.count

    delete projection_portefeuille_path(suivi: "csm")
    assert_redirected_to projection_portefeuille_path(suivi: "csm")
    assert_equal [ [ "am" ], [ "am" ], [] ], [ Projection::Departure.pluck(:suivi), Projection::Team.pluck(:suivi), Projection::Recruit.pluck(:suivi) ]
    assert_equal "Claire", owner_of(@c1, "csm")
  end

  test "each projection shows who follows the account on the other side, and filters on it" do
    post bulk_projection_portefeuille_path, params: { suivi: "csm", bulk_action: "assign", keys: [ key(@c2) ], target: "user:#{@david.id}", table: "comptes" }

    get projection_portefeuille_path(suivi: "am")
    rows = @controller.instance_variable_get(:@pc_pager).records.to_h { |e| [ e.account.id, @controller.other_labels(e) ] }
    assert_equal({ bo: "Claire", projected: "Claire" }, rows[@c1.id])
    assert_equal({ bo: "Claire", projected: "David" }, rows[@c2.id], "the CSM projection's move shows, BO beside it")
    assert_match "BO : Claire", @response.body
    assert_equal [ "Claire", "David", "Sans CSM" ], @controller.instance_variable_get(:@pc_other_options)

    get projection_portefeuille_path(suivi: "am", pc_others: [ "David" ])
    assert_equal [ @c2.id ], @controller.instance_variable_get(:@pc_pager).records.map { |e| e.account.id }

    get projection_portefeuille_path(suivi: "csm", ps_others: [ "AM Csm" ])
    assert_equal [ @free.id ], @controller.instance_variable_get(:@ps_pager).records.map { |e| e.account.id },
                 "the account without CSM shows its AM, to give it to them"
    assert_match "AM projeté", @response.body

    get export_projection_portefeuille_path(suivi: "csm")
    assert_match "AM projeté", @response.body.lines.first
    assert_match(/;AM Csm\r?$/, @response.body.lines.second)
  end

  test "the CSM plan de mouvements names CSMs" do
    post bulk_projection_portefeuille_path, params: { suivi: "csm", bulk_action: "assign", keys: [ key(@free) ], target: "user:#{@claire.id}", table: "sans_am" }
    get export_projection_portefeuille_path(suivi: "csm")
    assert_match "plan-mouvements-projection-csm-", @response.headers["Content-Disposition"]
    lines = @response.body.lines
    assert_match "CSM dans le BO;CSM projeté", lines.first
    assert_match "Sans CSM;Claire;Attribué (était sans CSM)", lines.second
  end
end
