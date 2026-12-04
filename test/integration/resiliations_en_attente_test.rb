require "test_helper"

# Temporary "Suivi des résiliations" rubric: produits flagged "A résilier" or renewed as "Nouveau contrat", each with
# its latest 2026 BO termination on the same company, risk and collège.
class ResiliationsEnAttenteTest < ActionDispatch::IntegrationTest
  # The Statut filter unchecked: every status, as the form sends it. Most tests here are about the matching, not
  # the default filter (see "shows only the statuses still to act on by default").
  EVERY_STATUT = { statuts: [ "" ] }.freeze

  setup do
    @admin = User.create!(email: "admin-resil@example.com", name: "Admin Resil", admin: true, active: true)
    @kam = User.create!(email: "kam-resil@example.com", name: "KAM Resil", role: "KAM", access: "Admin", active: true)
    @am = User.create!(email: "am-resil@example.com", name: "Am Suivi", active: true)
    acme = Company.create!(name: "ACME", user: @am)
    groupe = Company.create!(name: "Groupe Suivi", user: @am)
    @flagged = deal(acme, "Prévoyance", "Cadre", a_resilier: true)
    @nouveau = deal(acme, "Mutuelle", "Non cadre", statut_renouvellement: "Nouveau contrat")
    @without = deal(groupe, "Mutuelle", "Ensemble du personnel", a_resilier: true)
    deal(acme, "Mutuelle", "Cadre") # neither flagged nor a new contract: not followed

    BiAccount.create!(kind: "set", bi_id: 10, name: "Groupe Suivi", arr: 50_000, synced_at: Time.current)
    termination(1, social_name: "Acme SAS", product_type: 2, college_type: 1, operation_status: 0, created_on: Date.new(2026, 3, 1))
    termination(2, social_name: "ACME", name: "AXA - Prévoyance - Cadres", product_type: 2, college_type: 1,
      operation_status: 1, created_on: Date.new(2026, 9, 1))
    termination(3, social_name: "ACME", product_type: 2, college_type: 2, created_on: Date.new(2026, 10, 1)) # other collège
    termination(4, social_name: "ACME", product_type: 3, college_type: 2, operation_status: 8, created_on: Date.new(2026, 5, 1))
    termination(5, social_name: "Filiale", account_kind: "set", account_bi_id: 10, product_type: 2, college_type: 3) # other risk
  end

  def deal(company, produit, college, **attrs)
    ProduitDeal.create!({ company: company, produit: produit, college: college, assureur: "AXA", arr: 1_000, taux: 0,
      statut_renouvellement: "En cours" }.merge(attrs))
  end

  def termination(id, **attrs)
    BiPendingTermination.create!({ bi_id: id, account_kind: "user_pro", account_bi_id: 100 + id, user_pro_id: id,
      created_on: Date.new(2026, 10, 1), termination_date: Date.new(2026, 12, 31), synced_at: Time.current }.merge(attrs))
  end

  def listed
    @controller.instance_variable_get(:@pager).records.to_h { |r| [ r[:deal].id, r[:termination]&.bi_id ] }
  end

  test "shows only the statuses still to act on by default" do
    sign_in @admin
    get resiliations_en_attente_path
    # @nouveau's letter was sent by the insured: signed, so hidden until the Statut filter is touched.
    assert_equal({ @flagged.id => 2, @without.id => nil }, listed)
    assert_select ".checklist-filter-label", text: "Statut (5)"
    assert_select "#resiliations details.checklist-filter[open]", count: 0
    assert_select "#resiliations input[type=checkbox][name='statuts[]'][value='Annulée'][checked]"
    assert_select "#resiliations input[type=checkbox][name='statuts[]'][value=\"Envoyée par l'assuré\"]:not([checked])"
  end

  test "follows only the flagged produits and new contracts, each with its latest matching termination" do
    sign_in @admin
    get resiliations_en_attente_path, params: EVERY_STATUT
    assert_response :success
    assert_equal({ @flagged.id => 2, @nouveau.id => 4, @without.id => nil }, listed,
      "same company by name, same risk (santé et prévoyance covers both) and collège; the latest one wins")
    assert_equal({ count: 3, signed: 1, with_letter: 1, missing_letter: 1, excluded: 0 },
      @controller.instance_variable_get(:@all_total))
    assert_select "table.deals-table th", text: "Statut de résiliation"
    assert_select "table.deals-table th", text: /ARR/, count: 0
    assert_match "En attente de signature", @response.body
    assert_match "Envoyée par l&#39;assuré", @response.body, "BI status codes carry the BO's labels"
    assert_match "Aucune résiliation 2026 en cours", @response.body
    assert_select "button", text: "Connecter MCP SideCare"
    assert_select "a[href='https://www.sidecare.com/administration/dashboard'][target=_blank]", text: "Se connecter au BO"
    assert_select "[data-controller='live-refresh']", count: 0
  end

  test "a live BO overlay gives the produit its current status" do
    letter = BiPendingTermination.new(bi_id: 8, social_name: "ACME", product_type: 2, college_type: 1, operation_status: 7,
      account_kind: "user_pro", account_bi_id: 108, created_on: Date.new(2026, 10, 20))
    live = PendingTerminationsLive::Result.new(connected: true, read_at: Time.current,
      rows: BiPendingTermination.with_accounts([ letter ]))
    reader = Object.new
    reader.define_singleton_method(:read) { |**| live }
    PendingTerminationsLive.define_singleton_method(:new) { |**| reader }
    sign_in @admin
    get resiliations_en_attente_path, params: EVERY_STATUT
    assert_equal 8, listed[@flagged.id]
    assert_match "Annulée", @response.body
    assert_select "[data-controller='live-refresh']"
  ensure
    PendingTerminationsLive.singleton_class.remove_method(:new)
  end

  test "links to the termination in the BO, or to its user pro or company set when there is none" do
    BiAccount.create!(kind: "user_pro", bi_id: 30, name: "Solo SAS", arr: 0, synced_at: Time.current)
    solo = deal(Company.create!(name: "Solo", user: @am), "Mutuelle", "Cadre", a_resilier: true)
    deal(Company.create!(name: "Inconnue", user: @am), "Mutuelle", "Cadre", a_resilier: true)
    sign_in @admin
    get resiliations_en_attente_path, params: EVERY_STATUT
    assert_select "a[href='https://www.sidecare.com/administration/contract_terminations/2'][target=_blank]",
      text: "AXA - Prévoyance - Cadres"
    assert_select "a[href='https://www.sidecare.com/administration/company_sets/10']", text: "Groupe dans le BO"
    assert_select "a[href='https://www.sidecare.com/administration/user_pros/30']", text: "User pro dans le BO"
    assert_equal [ "user_pro", 30 ], @controller.instance_variable_get(:@pager).records.find { |r| r[:deal] == solo }[:bo_company]
    assert_match "Entreprise introuvable dans le BO", @response.body

    # The client's name links to its BO page too, termination or not.
    assert_select "a[href='https://www.sidecare.com/administration/user_pros/1'][title='Ouvrir le client dans le BO']",
      text: /ACME/, count: 2
    assert_select "a[href='https://www.sidecare.com/administration/company_sets/10'][title='Ouvrir le client dans le BO']",
      text: /Groupe Suivi/
    assert_select "a[title='Ouvrir le client dans le BO']", text: /Inconnue/, count: 0
  end

  test "a client found only through its termination links to the termination's company set" do
    BiAccount.create!(kind: "set", bi_id: 40, name: "Holding Voyages", arr: 0, synced_at: Time.current)
    deal(Company.create!(name: "Voyages Sud", user: @am), "Mutuelle", "Cadre", a_resilier: true)
    termination(20, social_name: "Voyages Sud", account_kind: "set", account_bi_id: 40, product_type: 1, college_type: 1)
    BiPendingTermination.find_by!(bi_id: 20).update!(user_pro_id: nil)
    sign_in @admin
    get resiliations_en_attente_path, params: EVERY_STATUT
    assert_select "a[href='https://www.sidecare.com/administration/company_sets/40'][title='Ouvrir le client dans le BO']",
      text: /Voyages Sud/
  end

  test "a group is searched on every user pro of its company set" do
    filiale = Company.create!(name: "Filiale Nord", user: @am)
    produit = deal(filiale, "Mutuelle", "Cadre", a_resilier: true)
    termination(6, social_name: "Filiale Nord", account_kind: "set", account_bi_id: 10, product_type: 2, college_type: 1)
    termination(7, social_name: "Filiale Sud", account_kind: "set", account_bi_id: 10, product_type: 1, college_type: 1)
    sign_in @admin
    get resiliations_en_attente_path, params: EVERY_STATUT
    assert_equal 7, listed[produit.id], "the termination sits on another user pro of the group"
  end

  test "a canceled termination leaves the letter missing, and gives way to a live one" do
    termination(8, social_name: "ACME", product_type: 2, college_type: 1, operation_status: 7, created_on: Date.new(2026, 10, 15))
    canceled_only = deal(Company.create!(name: "Annulée SA", user: @am), "Mutuelle", "Cadre", a_resilier: true)
    termination(9, social_name: "Annulee", product_type: 1, college_type: 1, operation_status: 7)
    sign_in @admin
    get resiliations_en_attente_path, params: EVERY_STATUT
    assert_equal 2, listed[@flagged.id], "the later canceled duplicate does not hide the letter awaiting signature"
    assert_equal 9, listed[canceled_only.id]
    assert_equal({ count: 4, signed: 1, with_letter: 1, missing_letter: 2, excluded: 0 }, @controller.instance_variable_get(:@all_total))

    get resiliations_en_attente_path, params: { **EVERY_STATUT, lettres: [ "Lettre attendue manquante" ] }
    assert_equal [ @without.id, canceled_only.id ].sort, listed.keys.sort
    get resiliations_en_attente_path, params: { **EVERY_STATUT, lettres: [ "Lettre éditée" ] }
    assert_equal [ @flagged.id ], listed.keys
    get resiliations_en_attente_path, params: { **EVERY_STATUT, lettres: [ "Déjà résilié" ] }
    assert_equal [ @nouveau.id ], listed.keys, "sent by the insured: signed"
  end

  test "a signed termination on any user pro of the group wins over a letter still in progress: already terminated" do
    BiAccount.create!(kind: "set", bi_id: 20, name: "Groupe ACME", arr: 0, synced_at: Time.current)
    groupe = deal(Company.create!(name: "Groupe ACME", user: @am), "Prévoyance", "Non cadre", a_resilier: true)
    termination(11, social_name: "ACME Est", account_kind: "set", account_bi_id: 20, product_type: 2, college_type: 2,
      operation_status: 5, created_on: Date.new(2026, 2, 1))
    termination(12, social_name: "ACME Ouest", account_kind: "set", account_bi_id: 20, product_type: 2, college_type: 2,
      operation_status: 1, created_on: Date.new(2026, 9, 1))
    termination(13, social_name: "ACME Ouest", account_kind: "set", account_bi_id: 20, product_type: 2, college_type: 2,
      operation_status: 0, created_on: Date.new(2026, 10, 1))
    sign_in @admin
    get resiliations_en_attente_path, params: EVERY_STATUT
    row = @controller.instance_variable_get(:@pager).records.find { |r| r[:deal] == groupe }
    assert_equal 11, row[:termination].bi_id, "the older signed letter beats the later ones still in progress"
    assert_equal [ 13, 12 ], row[:others].map(&:bi_id), "the others are kept aside, latest first"
    assert_match "2 autres résiliations écartées", @response.body
    get resiliations_en_attente_path, params: { **EVERY_STATUT, lettres: [ "Déjà résilié" ] }
    assert_includes listed.keys, groupe.id
  end

  test "no summary cards on top: the letter states are filtered from the table's Lettre filter" do
    sign_in @admin
    get resiliations_en_attente_path, params: EVERY_STATUT
    assert_select ".metric-card", count: 0
    assert_select ".checklist-filter-label", text: /Lettre/
  end

  test "a produit excluded by hand is hidden by default, out of the letter counts, until it is reinstated" do
    sign_in @am
    back = "http://www.example.com#{resiliations_en_attente_path(risques: [ "Mutuelle" ])}"
    post exclude_resiliations_en_attente_path, params: { deal_id: @without.id, reason: "  Lettre sur l'autre entité  " },
      headers: { "HTTP_REFERER" => back }
    assert_redirected_to back
    exclusion = TerminationExclusion.find_by!(deal: @without)
    assert_equal [ "Lettre sur l'autre entité", @am ], [ exclusion.reason, exclusion.user ]

    get resiliations_en_attente_path, params: EVERY_STATUT
    assert_equal({ count: 3, signed: 1, with_letter: 1, missing_letter: 0, excluded: 1 },
      @controller.instance_variable_get(:@all_total))
    assert_not_includes listed.keys, @without.id, "the excluded produits are left out until the Lettre filter is touched"
    assert_select ".checklist-filter-label", text: "Lettre (3)"
    # Every letter unchecked: the form's blank lettres[] shows them all, the excluded ones included.
    get resiliations_en_attente_path, params: { **EVERY_STATUT, lettres: [ "" ] }
    assert_includes listed.keys, @without.id
    assert_select "button", text: "Réintégrer", count: 1
    assert_match "Lettre sur l&#39;autre entité", @response.body
    get resiliations_en_attente_path, params: { **EVERY_STATUT, lettres: [ "Exclu" ] }
    assert_equal [ @without.id ], listed.keys
    get resiliations_en_attente_path, params: { **EVERY_STATUT, lettres: [ "Lettre attendue manquante" ] }
    assert_empty listed.keys

    post exclude_resiliations_en_attente_path, params: { deal_id: @without.id, reason: "" }
    assert_nil exclusion.reload.reason, "excluding again only updates the reason"
    post reinstate_resiliations_en_attente_path, params: { deal_id: @without.id }
    assert_not TerminationExclusion.exists?(deal_id: @without.id)
    get resiliations_en_attente_path, params: EVERY_STATUT
    assert_equal 1, @controller.instance_variable_get(:@all_total)[:missing_letter]

    reader = User.create!(email: "lecteur-excl@example.com", name: "Lecteur Excl", reader: true, active: true)
    sign_in reader
    post exclude_resiliations_en_attente_path, params: { deal_id: @without.id }
    assert_match "lecture seule", flash[:alert]
    assert_not TerminationExclusion.exists?(deal_id: @without.id)
    get resiliations_en_attente_path, params: EVERY_STATUT
    assert_select "button", text: "Exclure", count: 0
    assert_select "button", text: "Forcer signée", count: 0
  end

  test "a produit forced as signed and sent to the insurer counts as already terminated, whatever the BO shows" do
    sign_in @am
    # @flagged's letter is waiting for its signature in the BO; @without has none.
    post exclude_resiliations_en_attente_path, params: { deal_id: @flagged.id, kind: "signed", reason: "Signée hier" }
    assert_match "forcé « Signée - envoyée à l'assureur »", flash[:notice]
    post exclude_resiliations_en_attente_path, params: { deal_id: @without.id, kind: "signed" }
    assert_equal %w[signed signed], TerminationExclusion.where(deal: [ @flagged, @without ]).pluck(:kind)

    get resiliations_en_attente_path, params: EVERY_STATUT
    assert_equal({ count: 3, signed: 3, with_letter: 0, missing_letter: 0, excluded: 0 },
      @controller.instance_variable_get(:@all_total))
    assert_select "small", text: "Forcé à la main · BO : En attente de signature"
    assert_select "small", text: "Forcé à la main · BO : Aucune résiliation 2026 en cours"
    assert_select "button", text: "Annuler le forçage", count: 2
    assert_match "Signée hier", @response.body
    # Out of the default statuses (still to act on), in the signed one.
    get resiliations_en_attente_path
    assert_empty listed.keys
    get resiliations_en_attente_path, params: { statuts: [ "Signée - envoyée à l'assureur" ] }
    assert_equal [ @flagged.id, @without.id ].sort, listed.keys.sort

    post reinstate_resiliations_en_attente_path, params: { deal_id: @flagged.id }
    assert_match "rendu à son statut BO", flash[:notice]
    get resiliations_en_attente_path, params: EVERY_STATUT
    assert_equal 1, @controller.instance_variable_get(:@all_total)[:with_letter]
  end

  test "BI sync and live refresh go back to the page with its filters" do
    sign_in @admin
    back = "http://www.example.com#{resiliations_en_attente_path(risques: [ "Mutuelle" ])}"
    post sync_resiliations_en_attente_path, headers: { "HTTP_REFERER" => back }
    assert_redirected_to back
    assert_match "Synchronisation BI impossible", flash[:alert]
    post refresh_resiliations_en_attente_path, headers: { "HTTP_REFERER" => back }
    assert_redirected_to back
    assert_match "Connectez MCP SideCare", flash[:alert]
  end

  test "filters by team, risk, status and search" do
    sign_in @admin
    get resiliations_en_attente_path, params: { **EVERY_STATUT, statuts: [ "Aucune résiliation 2026 en cours" ] }
    assert_equal [ @without.id ], listed.keys
    get resiliations_en_attente_path, params: { **EVERY_STATUT, risques: [ "Prévoyance" ] }
    assert_equal [ @flagged.id ], listed.keys
    get resiliations_en_attente_path, params: { **EVERY_STATUT, q: "groupe" }
    assert_equal [ @without.id ], listed.keys

    kam_produit = deal(Company.create!(name: "Client KAM", user: @kam), "Mutuelle", "Cadre", a_resilier: true)
    get resiliations_en_attente_path, params: { **EVERY_STATUT, roles: [ "KAM" ] }
    assert_equal [ kam_produit.id ], listed.keys
    get resiliations_en_attente_path, params: { **EVERY_STATUT, roles: [ "AM" ] }
    assert_equal [ @flagged.id, @nouveau.id, @without.id ].sort, listed.keys.sort
  end

  test "every user sees the page and the sidebar links to it; the BI import stays with the administrators" do
    reader = User.create!(email: "lecteur-resil@example.com", name: "Lecteur Resil", reader: true, active: true)
    [ @am, reader ].each do |user|
      sign_in user
      get resiliations_en_attente_path, params: EVERY_STATUT
      assert_response :success
      assert_equal [ @flagged.id, @nouveau.id, @without.id ].sort, listed.keys.sort
      assert_select "a.app-nav-link.active", text: "Démarches de renouvellement"
      assert_select "button", text: "Synchroniser la BI", count: 0
      assert_select "button", text: "Connecter MCP SideCare", count: 0
    end

    sign_in @am
    post refresh_resiliations_en_attente_path
    assert_match "Connectez MCP SideCare", flash[:alert], "an AM may re-read the BO"
    post sync_resiliations_en_attente_path
    assert_redirected_to root_path
    assert_equal "Réservé aux administrateurs.", flash[:alert]

    sign_in reader
    post refresh_resiliations_en_attente_path
    assert_match "lecture seule", flash[:alert]

    sign_in @admin
    get resiliations_en_attente_path, params: EVERY_STATUT
    assert_select "button", text: "Synchroniser la BI"
    assert_select "button", text: "Connecter MCP SideCare"
  end

  test "an upsell signed or in progress is followed too, its letter matched on the company and risk alone" do
    other_am = User.create!(email: "am-upsell@example.com", name: "Am Upsell", active: true)
    nord = Company.create!(name: "Nord Logistique", user: @am)
    upsell = ->(produit, statut, **attrs) do
      UpsellDeal.create!({ company: nord, produit: produit, statut_signature: statut, nombre_salaries: 10,
        probabilite_signature: 50, arr: 0, taux: 0 }.merge(attrs))
    end
    signed = upsell.call("Prévoyance", "Signé", user: other_am)
    in_progress = upsell.call("Mutuelle/Prévoyance", "En cours")
    missing = upsell.call("Mutuelle", "En cours", company: Company.create!(name: "Sud Transports", user: @am))
    upsell.call("Mutuelle", "Non démarré")
    upsell.call("Mutuelle", "Perdu")
    termination(30, social_name: "Nord Logistique SAS", product_type: 2, college_type: 2, operation_status: 5) # any collège
    termination(31, social_name: "Nord Logistique", product_type: 1, college_type: 3, operation_status: 1)
    sign_in @admin
    get resiliations_en_attente_path, params: EVERY_STATUT
    found = listed.slice(signed.id, in_progress.id, missing.id)
    assert_equal({ signed.id => 30, in_progress.id => 30, missing.id => nil }, found,
      "Mutuelle/Prévoyance covers either risk, the signed letter first")
    assert_equal 6, listed.size, "not started and lost upsells are not followed"
    assert_equal({ count: 6, signed: 3, with_letter: 1, missing_letter: 2, excluded: 0 },
      @controller.instance_variable_get(:@all_total))
    assert_match "Upsell", @response.body

    get resiliations_en_attente_path, params: { **EVERY_STATUT, ams: [ "Am Upsell" ] }
    assert_equal [ signed.id ], listed.keys, "an upsell sits with its own AM"

    get resiliations_en_attente_path, params: { **EVERY_STATUT, types: [ "Upsell" ] }
    assert_equal [ signed.id, in_progress.id, missing.id ].sort, listed.keys.sort
    get resiliations_en_attente_path, params: { **EVERY_STATUT, types: [ "Renouvellement" ] }
    assert_equal [ @flagged.id, @nouveau.id, @without.id ].sort, listed.keys.sort
    assert_select ".checklist-filter-label", text: /Type de suivi/

    post exclude_resiliations_en_attente_path, params: { deal_id: missing.id, reason: "Lettre sur la holding" }
    assert TerminationExclusion.exists?(deal_id: missing.id)
  end

  test "an AM sees only their own produits and upsells, an administrator, a KAM or a lecteur everyone's" do
    other_am = User.create!(email: "am-autre@example.com", name: "Am Autre", active: true)
    theirs = deal(Company.create!(name: "Autre Client", user: other_am), "Mutuelle", "Cadre", statut_renouvellement: "Nouveau contrat")
    upsell = UpsellDeal.create!(company: Company.find_by!(name: "ACME"), user: other_am, produit: "Mutuelle",
      statut_signature: "Signé", nombre_salaries: 10, probabilite_signature: 50, arr: 0, taux: 0)

    sign_in @am
    get resiliations_en_attente_path, params: EVERY_STATUT
    assert_equal [ @flagged.id, @nouveau.id, @without.id ].sort, listed.keys.sort, "an upsell sits with its own AM"
    assert_equal 3, @controller.instance_variable_get(:@all_total)[:count]
    assert_select ".checklist-filter-label", text: /Équipe/, count: 0
    assert_select ".kanban-card", text: /Autre Client/, count: 0

    post onboarding_step_resiliations_en_attente_path, params: { company_id: theirs.company_id, step: "Contrat onboardé" }
    assert_equal "Élément introuvable.", flash[:alert]
    assert_not NewContractOnboarding.exists?(company_id: theirs.company_id)
    post exclude_resiliations_en_attente_path, params: { deal_id: theirs.id }
    assert_not TerminationExclusion.exists?(deal_id: theirs.id)

    sign_in other_am
    get resiliations_en_attente_path, params: EVERY_STATUT
    assert_equal [ theirs.id, upsell.id ].sort, listed.keys.sort

    reader = User.create!(email: "lecteur-tous@example.com", name: "Lecteur Tous", reader: true, active: true)
    [ @admin, @kam, reader ].each do |user|
      sign_in user
      get resiliations_en_attente_path, params: EVERY_STATUT
      assert_equal 5, listed.size
      assert_select ".checklist-filter-label", text: /Équipe/
    end
  end

  test "the new contracts' set-up is followed on a Kanban, one card per company" do
    acme = @nouveau.company
    second = deal(acme, "Prévoyance", "Non cadre", statut_renouvellement: "Nouveau contrat")
    sign_in @am
    get resiliations_en_attente_path, params: EVERY_STATUT
    assert_select ".kanban-column", count: 5
    assert_select ".kanban-column[aria-label='Fichier Sales à créer'] .kanban-card", count: 1, text: /ACME/
    assert_select ".kanban-column[aria-label='Fichier Sales créé'] .kanban-empty"
    assert_select ".kanban-card", { count: 1 }, "one card for the company's two new contracts, none for its produit to terminate"
    assert_select ".kanban-card .kanban-card-produit", count: 2
    assert_select ".kanban-card li", text: /Mutuelle\s+Non cadre · AXA/
    assert_select ".kanban-card li", text: /Prévoyance\s+Non cadre · AXA/

    back = "http://www.example.com#{resiliations_en_attente_path(risques: [ "Mutuelle" ])}"
    post onboarding_step_resiliations_en_attente_path, params: { company_id: acme.id, step: "Signature en attente" },
      headers: { "HTTP_REFERER" => back }
    assert_redirected_to back
    assert_equal [ "Signature en attente", @am ], NewContractOnboarding.find_by!(company: acme).then { |o| [ o.step, o.user ] }
    get resiliations_en_attente_path, params: EVERY_STATUT
    assert_select ".kanban-column[aria-label='Signature en attente'] .kanban-card", count: 1
    assert_select ".kanban-column[aria-label='Fichier Sales à créer'] .kanban-empty"

    post onboarding_step_resiliations_en_attente_path, params: { company_id: acme.id, step: "Perdu" }
    assert flash[:alert].present?
    assert_equal "Signature en attente", NewContractOnboarding.find_by!(company: acme).step
    post onboarding_step_resiliations_en_attente_path, params: { company_id: @without.company_id, step: "Contrat onboardé" }
    assert_equal "Cette entreprise n'a aucun nouveau contrat.", flash[:alert]
    assert_not NewContractOnboarding.exists?(company_id: @without.company_id)

    # The risk filter applies to the Kanban: the card stays while one of its new contracts does, with that one only.
    get resiliations_en_attente_path, params: { **EVERY_STATUT, risques: [ "Prévoyance" ] }
    assert_select ".kanban-card", count: 1
    assert_select ".kanban-card .kanban-card-produit", count: 1, text: "Prévoyance"

    # A company with no new contract left drops off the Kanban.
    [ @nouveau, second ].each { |d| d.update!(statut_renouvellement: "En cours") }
    get resiliations_en_attente_path, params: EVERY_STATUT
    assert_select ".kanban-card", count: 0
    [ @nouveau, second ].each { |d| d.update!(statut_renouvellement: "Nouveau contrat") }

    sign_in @admin
    get resiliations_en_attente_path, params: EVERY_STATUT
    assert_select ".kanban-column[aria-label='Signature en attente'] .kanban-card .kanban-card-am", text: /Am Suivi/
    assert_select ".kanban", { text: /Envoyée par l'assuré/, count: 0 }, "no termination status on the cards"
    assert_select ".kanban[data-controller='kanban'] .kanban-card[draggable='true'][data-company-id='#{acme.id}']"

    # A card dropped on another column is saved in JSON, the page staying where it is.
    post onboarding_step_resiliations_en_attente_path, params: { company_id: acme.id, step: "Nouveau contrat signé" }, as: :json
    assert_response :no_content
    assert_equal [ "Nouveau contrat signé", @admin ], NewContractOnboarding.find_by!(company: acme).then { |o| [ o.step, o.user ] }
    post onboarding_step_resiliations_en_attente_path, params: { company_id: acme.id, step: "Perdu" }, as: :json
    assert_response :unprocessable_entity
    assert_equal "Nouveau contrat signé", NewContractOnboarding.find_by!(company: acme).step
    assert_equal 1, NewContractOnboarding.count, "one step for the whole company"

    # The Kanban and the table share the same Équipe and AM selections.
    other_am = User.create!(email: "am-kanban@example.com", name: "Am Kanban", active: true)
    other = deal(Company.create!(name: "Client Kanban", user: other_am), "Mutuelle", "Cadre", statut_renouvellement: "Nouveau contrat")
    get resiliations_en_attente_path, params: { **EVERY_STATUT, ams: [ "Am Kanban" ] }
    assert_select "#nouveaux-contrats .checklist-filter-label", text: /AM \(1\)/
    assert_select "#nouveaux-contrats .checklist-filter-label", text: /Équipe/
    assert_select "#nouveaux-contrats details.checklist-filter[open]", count: 0
    assert_select "#resiliations details.checklist-filter[open]", count: 0
    assert_select ".kanban-card", count: 1, text: /Client Kanban/
    assert_equal [ other.id ], listed.keys, "the table follows the same filter"

    sign_in @am
    get resiliations_en_attente_path, params: EVERY_STATUT
    assert_select "#nouveaux-contrats .checklist-filter", { count: 0 }, "an AM only sees their own contracts"

    reader = User.create!(email: "lecteur-kanban@example.com", name: "Lecteur Kanban", reader: true, active: true)
    sign_in reader
    get resiliations_en_attente_path, params: EVERY_STATUT
    assert_select ".kanban-card select", count: 0
    assert_select ".kanban-card[draggable]", count: 0
    assert_select "[data-controller='kanban']", count: 0
    post onboarding_step_resiliations_en_attente_path, params: { company_id: acme.id, step: "Contrat onboardé" }
    assert_match "lecture seule", flash[:alert]
    assert_equal "Nouveau contrat signé", NewContractOnboarding.find_by!(company: acme).step
  end

  test "a new-contracts card carries the day its renewal mail was sent, its step changing by dragging only" do
    acme = @nouveau.company
    sign_in @am
    get resiliations_en_attente_path, params: EVERY_STATUT
    assert_select ".kanban-card select", { count: 0 }, "no step select on the cards"
    assert_select ".kanban-card form[data-kanban-step-form][hidden] input[name=company_id][value='#{acme.id}']"
    assert_select ".kanban-card .onboarding-card-rdv.is-empty input[type=date][name=mail_sent_on]"

    post onboarding_mail_date_resiliations_en_attente_path, params: { company_id: acme.id, mail_sent_on: "2026-12-03" }
    o = NewContractOnboarding.find_by!(company: acme)
    assert_equal [ Date.new(2026, 12, 3), "Fichier Sales à créer" ], [ o.mail_sent_on, o.step ]
    get resiliations_en_attente_path, params: EVERY_STATUT
    assert_select ".kanban-card input[name=mail_sent_on][value='2026-12-03']"
    assert_select ".kanban-card .onboarding-card-rdv.is-empty", count: 0

    post onboarding_mail_date_resiliations_en_attente_path, params: { company_id: acme.id, mail_sent_on: "pas une date" }
    assert_equal "Date d'envoi du mail invalide.", flash[:alert]
    post onboarding_step_resiliations_en_attente_path, params: { company_id: acme.id, step: "Signature en attente" }, as: :json
    assert_equal [ Date.new(2026, 12, 3), "Signature en attente" ], o.reload.then { |x| [ x.mail_sent_on, x.step ] }
    post onboarding_mail_date_resiliations_en_attente_path, params: { company_id: acme.id, mail_sent_on: "" }
    assert_nil o.reload.mail_sent_on

    other = Company.create!(name: "Autre Mail", user: User.create!(email: "am-mail@example.com", name: "Am Mail", active: true))
    deal(other, "Mutuelle", "Cadre", statut_renouvellement: "Nouveau contrat")
    post onboarding_mail_date_resiliations_en_attente_path, params: { company_id: other.id, mail_sent_on: "2026-12-03" }
    assert_equal "Élément introuvable.", flash[:alert]
    assert_not NewContractOnboarding.exists?(company: other)

    reader = User.create!(email: "lecteur-mail@example.com", name: "Lecteur Mail", reader: true, active: true)
    sign_in reader
    get resiliations_en_attente_path, params: EVERY_STATUT
    assert_select ".kanban-card input[name=mail_sent_on]", count: 0
    assert_select ".kanban-card", text: /Date envoi mail : non renseignée/
  end

  test "a transition AM follows the cards of the AM they replace, the companies keeping their AM" do
    relay = User.create!(email: "relay-resil@example.com", name: "Relais Resil", active: true)
    sign_in relay
    get resiliations_en_attente_path, params: EVERY_STATUT
    assert_empty listed.keys
    post onboarding_step_resiliations_en_attente_path, params: { company_id: @nouveau.company_id, step: "Contrat onboardé" }
    assert_equal "Élément introuvable.", flash[:alert]

    # Only the administrators name one.
    post transition_resiliations_en_attente_path, params: { user_id: @am.id, transition_user_id: relay.id }
    assert_nil @am.reload.transition_user_id
    sign_in @admin
    get resiliations_en_attente_path
    assert_select "#ams-de-transition select[name=transition_user_id]", count: 1
    post transition_resiliations_en_attente_path, params: { user_id: @am.id, transition_user_id: @am.id }
    assert_match "l'AM lui-même", flash[:alert]
    post transition_resiliations_en_attente_path, params: { user_id: @am.id, transition_user_id: relay.id }
    assert_equal "Les cartes de Am Suivi sont confiées à Relais Resil.", flash[:notice]
    @am.update!(active: false)

    sign_in relay
    get resiliations_en_attente_path, params: EVERY_STATUT
    assert_equal [ @flagged.id, @nouveau.id, @without.id ].sort, listed.keys.sort
    assert_select "#ams-de-transition", count: 0
    assert_select ".kanban-card-am", text: /Am Suivi\s*· transition : Relais Resil/
    post onboarding_step_resiliations_en_attente_path, params: { company_id: @nouveau.company_id, step: "Contrat onboardé" }
    assert_equal "Contrat onboardé", NewContractOnboarding.find_by!(company_id: @nouveau.company_id).step
    post exclude_resiliations_en_attente_path, params: { deal_id: @without.id }
    assert TerminationExclusion.exists?(deal_id: @without.id)
    assert_equal @am, @nouveau.company.reload.user, "the company keeps its AM, and so its NRR"

    sign_in @admin
    get resiliations_en_attente_path, params: { **EVERY_STATUT, lettres: [ "" ], ams: [ "Relais Resil" ] }
    assert_equal 3, listed.size, "the AM filter on the transition AM shows the cards they took over"
    post transition_resiliations_en_attente_path, params: { user_id: @am.id, transition_user_id: "" }
    assert_equal "Am Suivi n'a plus d'AM de transition.", flash[:notice]
    sign_in relay
    get resiliations_en_attente_path, params: EVERY_STATUT
    assert_empty listed.keys
  end
end
