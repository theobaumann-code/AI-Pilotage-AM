require "test_helper"

# "Gestion des droits": admins set the ceiling of accounts per role on the AM and CSM sides (AccountLimit), and filter
# the roster by role and access.
class GestionDroitsAccountLimitsTest < ActionDispatch::IntegrationTest
  setup do
    @admin = User.create!(email: "admin-plafonds@example.com", name: "Admin Plafonds", admin: true, active: true)
    @kam = User.create!(email: "kam-plafonds@example.com", name: "Kam Plafonds", role: "KAM", access: "Utilisateur", active: true)
    @csm = User.create!(email: "csm-plafonds@example.com", name: "Csm Plafonds", role: "CSM", access: "Lecteur", active: true)
    @am = User.create!(email: "am-plafonds@example.com", name: "Am Plafonds", role: "AM Small Market", access: "Utilisateur", active: true)
  end

  test "the page shows every role's ceilings, defaults first" do
    sign_in @admin
    get gestion_droits_path
    assert_response :success
    assert_select "input[name='limits[am][kam]'][value='35']"
    assert_select "input[name='limits[csm][csm]'][value='50']"
    assert_select "input[name='limits[am][am_small]'][value='54']"
  end

  test "an admin changes the ceilings, used everywhere, and only the changed ones are stored" do
    sign_in @admin
    patch account_limits_gestion_droits_path, params: { limits: { am: { kam: "30", am_small: "54" }, csm: { csm: "45" } } }
    assert_redirected_to gestion_droits_path(anchor: "plafonds")
    assert_equal({ "am" => { "kam" => 30 }, "csm" => { "csm" => 45 } }, AppSetting.instance.account_limits)
    assert_equal 30, @kam.reload.account_limit
    assert_equal 54, @am.account_limit
    assert_equal 45, PortfolioSuivi.new("csm").account_limit(@csm.role)
    assert_equal 45, PortfolioSuivi.new("csm").hors_outil_limit
    assert_equal 54, User.new(name: "x").account_limit, "no role keeps the default"
  end

  test "an invalid ceiling is refused" do
    sign_in @admin
    patch account_limits_gestion_droits_path, params: { limits: { am: { kam: "-3" } } }
    assert_redirected_to gestion_droits_path(anchor: "plafonds")
    assert_match "Plafond invalide", flash[:alert]
    assert_equal({}, AppSetting.instance.account_limits)
  end

  test "a non-admin cannot change the ceilings" do
    sign_in @am
    patch account_limits_gestion_droits_path, params: { limits: { am: { kam: "1" } } }
    assert_equal({}, AppSetting.instance.account_limits)
  end

  test "the roster filters by role and by access" do
    sign_in @admin
    get gestion_droits_path, params: { am_role: "CSM" }
    assert_match "Csm Plafonds", @response.body
    assert_no_match "Kam Plafonds", @response.body

    get gestion_droits_path, params: { am_role: "none" }
    assert_match "Admin Plafonds", @response.body
    assert_no_match "Am Plafonds", @response.body

    get gestion_droits_path, params: { am_access: "Utilisateur" }
    assert_match "Kam Plafonds", @response.body
    assert_match "Am Plafonds", @response.body
    assert_no_match "Csm Plafonds", @response.body
  end
end
