require "test_helper"

# Being a KAM is a role in the organisation, not a right on the site: a KAM with "Utilisateur" access is held to the
# same limits as an AM, and only the "Admin" access opens the admin-only actions - for a KAM as for anyone.
class KamPrivilegesTest < ActionDispatch::IntegrationTest
  setup do
    @kam = User.create!(email: "kam-priv@example.com", name: "Kam Priv", role: "KAM", active: true)
    @kam_admin = User.create!(email: "kam-admin-priv@example.com", name: "Kam Admin Priv", role: "KAM", access: "Admin", active: true)
    @am = User.create!(email: "am-priv@example.com", name: "Am Priv", active: true)
  end

  test "a KAM without admin access cannot reach an admin-only page, a KAM with it can" do
    sign_in @kam
    get new_import_path
    assert_redirected_to root_path

    sign_in @kam_admin
    get new_import_path
    assert_response :success
  end

  test "a KAM without admin access cannot create a user" do
    sign_in @kam
    assert_no_difference "User.count" do
      post users_path, params: { user: { name: "New Hire", email: "new-hire@example.com" } }
    end
  end

  test "a KAM with admin access edits another AM's contract-of-record fields" do
    company = Company.create!(name: "Client Kam Priv", user: @am)
    deal = ProduitDeal.create!(company: company, produit: "Mutuelle", identifiant: "kam-priv-1",
      college: "Cadre", assureur: "AXA", arr: 10_000, taux: 0, statut_renouvellement: "En cours")

    sign_in @kam_admin
    patch deal_path(deal), params: { deal: { arr: 20_000 }, redirect_user_id: @am.id }
    assert_in_delta 20_000, deal.reload.arr, 0.01
  end

  test "a KAM can be named référent whatever their access" do
    company = Company.create!(name: "Client Référent Kam", user: @am)
    company.referent = @kam
    assert company.valid?
    company.referent = @am
    assert_not company.valid?
  end
end
