require "test_helper"

class UpsellDealTest < ActiveSupport::TestCase
  setup do
    @user = User.create!(email: "am2@example.com", name: "AM Deux", active: true)
    @company = Company.create!(name: "Cabinet Upsell", user: @user)
  end

  def build_deal(overrides = {})
    UpsellDeal.new({
      company: @company,
      produit: "Mutuelle",
      college: "Ensemble du personnel",
      nombre_salaries: 10,
      probabilite_signature: 50,
      statut_signature: "En cours"
    }.merge(overrides))
  end

  test "valid with all required fields" do
    assert build_deal.valid?
  end

  test "college must be one of ProduitDeal's known values" do
    assert_not build_deal(college: "Bogus").valid?
    assert build_deal(college: "Cadre").valid?
  end

  test "college defaults to the same catalog's first entry when left unset, instead of failing presence" do
    deal = UpsellDeal.new(company: @company, produit: "Mutuelle", nombre_salaries: 10,
      probabilite_signature: 50, statut_signature: "En cours")
    assert_equal ProduitDeal::COLLEGES.first, deal.college
  end

  test "accepts the combined Mutuelle/Prévoyance produit (upsell-only)" do
    assert build_deal(produit: "Mutuelle/Prévoyance").valid?
  end

  test "marking Signé always forces probabilite_signature to 100" do
    deal = build_deal(probabilite_signature: 40, statut_signature: "Signé")
    deal.valid?
    assert_equal 100, deal.probabilite_signature
  end

  test "Signé Sales counts as signed exactly like Signé: forced to 100, decided, and back to 0 when reopened" do
    deal = build_deal(probabilite_signature: 40, statut_signature: "Signé Sales")
    deal.save!
    assert_equal 100, deal.probabilite_signature
    assert deal.signed?
    assert deal.decided?
    assert_in_delta deal.upsell_amount, deal.projection, 0.01

    deal.update!(statut_signature: "En cours")
    assert_equal 0, deal.probabilite_signature
  end

  test "Go Client forces the % de chance to 100 without being signed, and reopening resets it to 0" do
    deal = build_deal(probabilite_signature: 40, statut_signature: "Go Client")
    deal.save!
    assert_equal 100, deal.probabilite_signature
    assert deal.decided?
    assert_not deal.signed?
    assert_not deal.bonus_csm_du?
    assert_in_delta deal.upsell_amount, deal.projection, 0.01

    deal.update!(probabilite_signature: 60)
    assert_equal 100, deal.probabilite_signature

    deal.update!(statut_signature: "En cours")
    assert_equal 0, deal.probabilite_signature
  end

  test "moving from Go Client to Signé keeps the % de chance at 100" do
    deal = build_deal(statut_signature: "Go Client")
    deal.save!
    deal.update!(statut_signature: "Signé")
    assert_equal 100, deal.probabilite_signature
    assert deal.signed?
  end

  test "the CSM bonus is only due on a Signé upsell, never on a Signé Sales one" do
    assert build_deal(statut_signature: "Signé").bonus_csm_du?
    assert_not build_deal(statut_signature: "Signé Sales").bonus_csm_du?
    assert_not build_deal(statut_signature: "En cours").bonus_csm_du?
  end

  test "a Signé Sales upsell can never stay marked as bonus versé" do
    deal = build_deal(statut_signature: "Signé")
    deal.save!
    deal.update!(bonus_verse: true)
    assert deal.bonus_verse?

    deal.update!(statut_signature: "Signé Sales")
    assert_not deal.bonus_verse?

    deal.update!(bonus_verse: true)
    assert_not deal.reload.bonus_verse?
  end

  test "probabilite_signature is left untouched for non-signed statuses" do
    deal = build_deal(probabilite_signature: 40, statut_signature: "En cours")
    deal.valid?
    assert_equal 40, deal.probabilite_signature
  end

  test "moving off Signé resets the forced 100 back to 0 instead of leaving it stuck" do
    deal = build_deal(probabilite_signature: 40, statut_signature: "Signé")
    deal.save!
    assert_equal 100, deal.probabilite_signature

    deal.update!(statut_signature: "En cours")
    assert_equal 0, deal.probabilite_signature
  end

  test "marking Perdu forces probabilite_signature to 0, so a lost deal contributes nothing to the projection" do
    deal = build_deal(probabilite_signature: 70, statut_signature: "En cours")
    deal.save!
    assert_operator deal.projection, :>, 0

    deal.update!(statut_signature: "Perdu")
    assert_equal 0, deal.probabilite_signature
    assert_equal 0, deal.projection
    assert deal.lost?
    assert deal.decided?
  end

  test "a lost deal stays at 0 even if a probability is submitted with it, and nothing is restored when reopened" do
    deal = build_deal(probabilite_signature: 70, statut_signature: "Perdu")
    deal.save!
    assert_equal 0, deal.probabilite_signature

    deal.update!(probabilite_signature: 55)
    assert_equal 0, deal.probabilite_signature

    deal.update!(statut_signature: "En cours")
    assert_equal 0, deal.probabilite_signature
    assert_not deal.decided?
  end

  test "editing another field on an already-non-signed upsell does not touch probabilite_signature" do
    deal = build_deal(probabilite_signature: 40, statut_signature: "En cours")
    deal.save!

    deal.update!(nombre_salaries: 12)
    assert_equal 40, deal.probabilite_signature
  end

  test "arr is computed as nombre_salaries × rate per produit — mutuelle tax-adjusted and affiliation-weighted, prévoyance affiliation-weighted" do
    mutuelle_rate = (140.0 / 1.1532) * 0.8
    prevoyance_rate = 36.0 * 0.95

    mutuelle = build_deal(produit: "Mutuelle", nombre_salaries: 10)
    mutuelle.save!
    assert_in_delta 10 * mutuelle_rate, mutuelle.arr, 0.01

    prevoyance = build_deal(produit: "Prévoyance", nombre_salaries: 10)
    prevoyance.save!
    assert_in_delta 10 * prevoyance_rate, prevoyance.arr, 0.01

    combined = build_deal(produit: "Mutuelle/Prévoyance", nombre_salaries: 10)
    combined.save!
    assert_in_delta 10 * (mutuelle_rate + prevoyance_rate), combined.arr, 0.01
  end

  test "a larger headcount always yields a larger arr for the same produit — the whole point of the switch away from Bonus Tracker" do
    smaller = build_deal(produit: "Mutuelle/Prévoyance", nombre_salaries: 140)
    smaller.save!
    larger = build_deal(produit: "Mutuelle/Prévoyance", nombre_salaries: 300)
    larger.save!

    assert larger.arr > smaller.arr
  end

  test "arr recomputes on every save, regardless of statut_signature — every upsell gets a real, comparable figure" do
    mutuelle_rate = (140.0 / 1.1532) * 0.8
    deal = build_deal(produit: "Mutuelle", nombre_salaries: 10, statut_signature: "Perdu")
    deal.save!
    assert_in_delta 10 * mutuelle_rate, deal.arr, 0.01

    deal.update!(nombre_salaries: 20)
    assert_in_delta 20 * mutuelle_rate, deal.arr, 0.01
  end

  test "upsell_amount reads the computed arr, and the deal is always arr_estimable? under the new formula" do
    deal = build_deal(produit: "Mutuelle", nombre_salaries: 10)
    deal.save!
    assert_in_delta deal.arr, deal.upsell_amount, 0.01
    assert deal.arr_estimable?
    assert_match "10 salarié(s)", deal.arr_estimation_reference
    assert_equal "generique-par-salarie-v2", deal.arr_estimation_formula_version
  end

  test "identifiant uniqueness does not apply to upsells (no identifiant column meaning here)" do
    build_deal.save!
    assert build_deal.valid?, "a second upsell for the same company+produit should not collide on identifiant"
  end

  test "does not allow duplicate identifiants across produit deals to affect upsells" do
    ProduitDeal.create!(
      company: @company, produit: "Mutuelle", identifiant: "999",
      college: "Cadre", assureur: "AXA", statut_renouvellement: "En cours"
    )
    assert build_deal.valid?
  end
end
