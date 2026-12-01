require "test_helper"

# The "+ Nouvel AM" form and the ✎ panel of Gestion des droits offer two separate selectors: the "Rôle" in the
# organisation and the "Accès" to the site.
class UserRoleManagementTest < ActionDispatch::IntegrationTest
  setup do
    @admin = User.create!(email: "admin-role@example.com", name: "Admin Role", admin: true, active: true)
  end

  test "creating a KAM leaves them a plain user unless admin access is picked too" do
    sign_in @admin
    post users_path, params: { user: { name: "New Kam", email: "new-kam@example.com", role: "KAM", access: "Utilisateur" } }
    kam = User.find_by!(email: "new-kam@example.com")
    assert_equal [ :kam, false ], [ kam.role, kam.admin? ]

    post users_path, params: { user: { name: "Kam Admin", email: "kam-admin@example.com", role: "KAM", access: "Admin" } }
    assert_equal [ :kam, true ], User.find_by!(email: "kam-admin@example.com").then { |u| [ u.role, u.admin? ] }
  end

  test "a blank access takes the one the role suggests" do
    sign_in @admin
    post users_path, params: { user: { name: "New CSM", email: "new-csm@example.com", role: "CSM", access: "" } }
    assert_equal "Lecteur", User.find_by!(email: "new-csm@example.com").access
  end

  test "the edit panel changes the role and the access independently" do
    am = User.create!(email: "role-edit@example.com", name: "Role Edit", active: true)
    sign_in @admin

    patch user_path(am), params: { user: { name: am.name, email: am.email, role: "TL AM", access: "Utilisateur" } }
    assert_equal [ :tl_am, "Utilisateur" ], am.reload.then { |u| [ u.role, u.access ] }

    patch user_path(am), params: { user: { name: am.name, email: am.email, role: "AM", access: "Admin" } }
    assert_equal [ :am_small, "Admin" ], am.reload.then { |u| [ u.role, u.access ] }

    patch user_path(am), params: { user: { name: am.name, email: am.email, role: "", access: "Admin" } }
    assert_equal [ nil, "Sans rôle" ], am.reload.then { |u| [ u.role, u.role_label ] }
  end

  test "the last active admin keeps admin access, whatever role they move to" do
    sign_in @admin

    patch user_path(@admin), params: { user: { name: @admin.name, email: @admin.email, role: "AM", access: "Utilisateur" } }
    assert @admin.reload.admin?, "the last admin must stay admin"
    assert_match "au moins un administrateur", flash[:alert].to_s

    patch user_path(@admin), params: { user: { name: @admin.name, email: @admin.email, role: "Head of CSM", access: "Admin" } }
    assert_equal [ :head_csm, true ], @admin.reload.then { |u| [ u.role, u.admin? ] }
  end

  test "Gestion des droits shows a role column and an access column" do
    User.create!(email: "kam-cols@example.com", name: "Kam Cols", role: "KAM", active: true)
    sign_in @admin
    get gestion_droits_path
    assert_response :success
    assert_select "th", text: /Rôle/
    assert_select "th", text: /Accès/
    assert_match(/badge kam">KAM</, @response.body)
    assert_match(/badge ok">Admin</, @response.body)
    assert_equal User::ACCESS_LEVELS, css_select("#edit-am-access option").map(&:text)
    assert_includes css_select("#edit-am-role option").map(&:text), "Sans rôle"

    get gestion_droits_path, params: { am_sort: "access", am_dir: "asc" }
    assert_response :success
  end
end
