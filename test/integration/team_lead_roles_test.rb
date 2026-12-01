require "test_helper"

# TL AM (admin rights) and TL Customer Care (user rights) as roles one can pick in Gestion des droits.
class TeamLeadRolesTest < ActionDispatch::IntegrationTest
  setup do
    @admin = User.create!(email: "admin-tl@example.com", name: "Admin TL", admin: true, active: true)
    @second_admin = User.create!(email: "admin2-tl@example.com", name: "Admin Deux TL", admin: true, active: true)
    @am = User.create!(email: "am-tl@example.com", name: "AM TL", active: true)
    sign_in @admin
  end

  test "an admin creates a TL AM (admin rights) and a TL Customer Care (user rights)" do
    post users_path, params: { user: { name: "Nouveau TL AM", email: "nouveau-tlam@example.com", role: "TL AM" } }
    tl_am = User.find_by!(email: "nouveau-tlam@example.com")
    assert_equal [ true, "TL AM", :tl_am ], [ tl_am.admin?, tl_am.poste, tl_am.role ]

    post users_path, params: { user: { name: "Nouveau TL CC", email: "nouveau-tlcc@example.com", role: "TL Customer Care" } }
    tl_cc = User.find_by!(email: "nouveau-tlcc@example.com")
    assert_equal [ false, false, "TL Customer Care" ], [ tl_cc.admin?, tl_cc.kam?, tl_cc.poste ]
  end

  test "an existing user is switched to a team-lead role from the edit panel, and back, without touching their access" do
    patch user_path(@am), params: { user: { name: @am.name, email: @am.email, role: "TL Customer Care" } }
    assert_equal "TL Customer Care", @am.reload.poste

    patch user_path(@am), params: { user: { name: @am.name, email: @am.email, role: "TL AM" } }
    assert_equal [ false, "TL AM" ], [ @am.reload.admin?, @am.poste ], "the role alone grants no admin access"

    patch user_path(@am), params: { user: { name: @am.name, email: @am.email, role: "AM" } }
    assert_equal [ false, "AM Small Market" ], [ @am.reload.admin?, @am.poste ]
  end

  test "the last-admin safeguard looks at the access, never at the role" do
    @second_admin.update!(role: "TL AM")
    patch user_path(@admin), params: { user: { name: @admin.name, email: @admin.email, access: "Utilisateur" } }
    assert_not @admin.reload.admin?, "another admin (the TL AM) remains, so the first can step down"

    # now the TL AM is the only admin left: their access can't be lowered, but their role can change
    sign_out :user
    sign_in @second_admin
    patch user_path(@second_admin), params: { user: { name: @second_admin.name, email: @second_admin.email, access: "Utilisateur" } }
    assert @second_admin.reload.admin?
    assert_match "au moins un administrateur", flash[:alert].to_s

    patch user_path(@second_admin), params: { user: { name: @second_admin.name, email: @second_admin.email, role: "AM", access: "Admin" } }
    assert_equal [ :am_small, true ], [ @second_admin.reload.role, @second_admin.admin? ]
  end

  test "with their default access, a TL AM reaches admin-only pages, a TL Customer Care does not" do
    tl_am = User.create!(email: "tlam-rights@example.com", name: "TL AM Rights", role: "TL AM", active: true)
    tl_cc = User.create!(email: "tlcc-rights@example.com", name: "TL CC Rights", role: "TL Customer Care", active: true)

    sign_out :user
    sign_in tl_am
    get attribution_portefeuille_path
    assert_response :success
    get gestion_droits_path
    assert_response :success

    sign_out :user
    sign_in tl_cc
    get attribution_portefeuille_path
    assert_response :redirect
    get gestion_droits_path
    assert_response :redirect
  end

  test "Gestion des droits offers the new roles, shows them as badges, and sorts them" do
    User.create!(email: "tlam-badge@example.com", name: "TL AM Badge", role: "TL AM", active: true)
    User.create!(email: "tlcc-badge@example.com", name: "TL CC Badge", role: "TL Customer Care", active: true)
    get gestion_droits_path
    assert_response :success
    assert_match(/<option value="TL AM">TL AM<\/option>/, @response.body[/id="edit-am-role".*?<\/select>/m])
    assert_match(/<option value="TL Customer Care">TL Customer Care<\/option>/, @response.body[/id="edit-am-role".*?<\/select>/m])
    assert_match(/badge tl">TL AM</, @response.body)
    assert_match(/badge tl">TL Customer Care</, @response.body)

    get gestion_droits_path, params: { am_sort: "role", am_dir: "asc" }
    assert_response :success
  end

  test "in the Équipe filters the team leads belong to the AM team: no separate option, picked with AM" do
    tl_am = User.create!(email: "tlam-filter@example.com", name: "TL AM Filter", role: "TL AM", active: true)
    tl_cc = User.create!(email: "tlcc-filter@example.com", name: "TL CC Filter", role: "TL Customer Care", active: true)
    kam = User.create!(email: "kam-filter@example.com", name: "KAM Filter", role: "KAM", access: "Admin", active: true)
    [ tl_am, tl_cc, kam, @am ].each do |owner|
      company = Company.create!(name: "Client #{owner.name}", user: owner)
      ProduitDeal.create!(company: company, produit: "Mutuelle", identifiant: "tlf-#{owner.id}", college: "Cadre", assureur: "AXA",
        arr: 1_000, statut_renouvellement: "En cours", risque_churn: 10)
    end

    # only the three teams are offered
    get pilotage_path
    assert_response :success
    assert_equal [ "AM", "KAM", "Sans rôle", "Non accompagné" ], @response.body.scan(/name="summary_roles\[\]" value="([^"]+)"/).flatten,
      "the teams plus the existing Non accompagné option - no team-lead entries"
    assert_no_match(/value="TL AM"/, @response.body)
    assert_equal [ "AM", "KAM", "Sans rôle", "AM", "AM" ], [ tl_am, kam, @admin, tl_cc, @am ].map(&:team_label)

    # Autres statistiques: team AM = the AM and both team leads
    get autres_statistiques_path, params: { roles: [ "AM" ] }
    assert_equal [ @am.id, tl_am.id, tl_cc.id ].sort, @controller.instance_variable_get(:@scoped_user_ids).sort
    get autres_statistiques_path, params: { roles: [ "Sans rôle" ] }
    assert_equal [ @admin.id, @second_admin.id ].sort, @controller.instance_variable_get(:@scoped_user_ids).sort,
      "the people without a role: a TL AM has admin access but sits in the AM team"
    get autres_statistiques_path, params: { roles: [ "KAM" ] }
    assert_equal [ kam.id ], @controller.instance_variable_get(:@scoped_user_ids)

    # Vue globale: the summary cards and each table follow the same rule
    get pilotage_path, params: { summary_roles: [ "AM" ] }
    assert_equal 3, @controller.instance_variable_get(:@global_summary).companies.size
    get pilotage_path, params: { produit_roles: [ "AM" ] }
    assert_equal [ "Client AM TL", "Client TL AM Filter", "Client TL CC Filter" ], @controller.instance_variable_get(:@global_produits).map { |d| d.company.name }.sort
    get pilotage_path, params: { risque_roles: [ "KAM" ] }
    assert_equal [ "Client KAM Filter" ], @controller.instance_variable_get(:@at_risk_companies).map { |r| r[:company].name }
  end


  test "the sidebar shows a team lead's role and their access" do
    tl = User.create!(email: "tlam-side@example.com", name: "TL AM Side", role: "TL AM", active: true)
    sign_out :user
    sign_in tl
    get pilotage_path
    assert_match(/<small>TL AM · Admin<\/small>/, @response.body)
  end
end
