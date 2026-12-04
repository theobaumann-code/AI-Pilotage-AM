require "test_helper"
require_relative "../arr_et_primes_fixture"

# "Onboarding en cours": the HubSpot deals handed to an AM, through their onboarding.
class OnboardingEnCoursTest < ActionDispatch::IntegrationTest
  setup do
    @am = User.create!(email: "am-onb@sidecare.com", name: "Claire AM", active: true, poste: User::POSTE_AM)
    @other = User.create!(email: "am2-onb@sidecare.com", name: "Paul AM", active: true, poste: User::POSTE_KAM)
    @admin = User.create!(email: "admin-onb@sidecare.com", name: "Admin Onb", admin: true, active: true)
    @reader = User.create!(email: "reader-onb@sidecare.com", name: "Lecteur Onb", reader: true, active: true)
    @mine = HubspotDealAssignment.create!(hubspot_deal_id: "12", deal_name: "Garage Beta", sales_name: "Marc Sales",
                                          deal_url: "https://app.hubspot.com/contacts/4242/record/0-3/12", user: @am, assigned_by: @admin)
    @theirs = HubspotDealAssignment.create!(hubspot_deal_id: "16", deal_name: "Pharmacie Epsilon", user: @other,
                                            onboarding_step: "Onboarding en cours")
  end

  def column(step)
    css_select(".kanban-column[data-step='#{step}'] .kanban-card .onboarding-card-name strong").map { |n| n.text.strip }
  end

  test "an admin sees every AM's deals by onboarding step, with their sales and AM" do
    sign_in @admin
    get onboarding_en_cours_path
    assert_response :success
    assert_equal [ "Onboarding à faire", "Onboarding en cours", "Mail en attente", "Onboarding fait" ],
                 css_select(".kanban-column-title span:first-child").map { |n| n.text.strip }
    assert_equal [ "Garage Beta" ], column("Onboarding à faire")
    assert_equal [ "Pharmacie Epsilon" ], column("Onboarding en cours")
    # The AM shows once per card (the admin's pill is the reassign select) and the column alone gives the step.
    assert_select ".kanban-card .onboarding-card-am", count: 2
    assert_select ".onboarding-card-am select[aria-label='AM de Garage Beta'] option[selected]", text: "Claire AM"
    assert_select ".kanban-card select[name=step]", count: 0
    assert_select ".onboarding-card-sales", text: /Sales : Marc Sales/
    assert_select ".onboarding-card-sales", text: /Sales : inconnu/
    assert_select "select[aria-label='AM de Pharmacie Epsilon'] option[selected]", text: "Paul AM"
    assert_select "a[href=?]", @mine.deal_url

    get onboarding_en_cours_path(ams: [ "Paul AM" ])
    assert_equal [], column("Onboarding à faire")
    get onboarding_en_cours_path(roles: [ "KAM" ])
    assert_equal [ [], [ "Pharmacie Epsilon" ] ], [ column("Onboarding à faire"), column("Onboarding en cours") ]
    get onboarding_en_cours_path(roles: [ "AM" ])
    assert_equal [ [ "Garage Beta" ], [] ], [ column("Onboarding à faire"), column("Onboarding en cours") ]
    get onboarding_en_cours_path(q: "garage")
    assert_equal [ "Garage Beta" ], column("Onboarding à faire")

    csm = User.create!(email: "csm-filter@sidecare.com", name: "Chloé CSM", active: true, poste: User::POSTE_CSM, reader: true)
    @theirs.update!(csm: csm)
    get onboarding_en_cours_path
    assert_select "input[name='csms[]'][value=?]", "Chloé CSM"
    get onboarding_en_cours_path(csms: [ "Chloé CSM" ])
    assert_equal [ [], [ "Pharmacie Epsilon" ] ], [ column("Onboarding à faire"), column("Onboarding en cours") ]
    get onboarding_en_cours_path(csms: [ "Sans CSM" ])
    assert_equal [ [ "Garage Beta" ], [] ], [ column("Onboarding à faire"), column("Onboarding en cours") ]
  end

  test "an AM sees and moves only their own deals" do
    sign_in @am
    get onboarding_en_cours_path
    assert_equal [ "Garage Beta" ], column("Onboarding à faire")
    assert_equal [], column("Onboarding en cours")

    assert_select ".onboarding-check input[type=checkbox]:not([disabled])", count: 4
    assert_select "form[action=?]", reassign_onboarding_en_cours_path, count: 0
    post step_onboarding_en_cours_path, params: { assignment_id: @mine.id, step: "Onboarding en cours" }, as: :json
    assert_response :no_content
    assert_equal [ "Onboarding en cours", @am ], [ @mine.reload.onboarding_step, @mine.onboarding_by ]

    post step_onboarding_en_cours_path, params: { assignment_id: @theirs.id, step: "Onboarding fait" }, as: :json
    assert_response :unprocessable_entity
    assert_equal "Onboarding en cours", @theirs.reload.onboarding_step
    post step_onboarding_en_cours_path, params: { assignment_id: @mine.id, step: "N'importe quoi" }, as: :json
    assert_response :unprocessable_entity
  end

  test "a deal is only done once its four checks are ticked, and keeps them while done" do
    sign_in @am
    post step_onboarding_en_cours_path, params: { assignment_id: @mine.id, step: "Onboarding fait" }, as: :json
    assert_response :unprocessable_entity
    assert_match(/Cochez tous les points de contrôle/, response.parsed_body["error"])
    assert_equal "Onboarding à faire", @mine.reload.onboarding_step

    HubspotDealAssignment::CHECKS.each_key do |key|
      post check_onboarding_en_cours_path, params: { assignment_id: @mine.id, check: key, value: "1" }
      assert_redirected_to onboarding_en_cours_path
    end
    assert @mine.reload.checks_done?
    get onboarding_en_cours_path
    assert_select ".onboarding-checks .badge.ok", text: "4/4"
    @mine.update!(date_rdv: Date.new(2026, 11, 2))

    post step_onboarding_en_cours_path, params: { assignment_id: @mine.id, step: "Onboarding fait" }, as: :json
    assert_response :no_content
    post check_onboarding_en_cours_path, params: { assignment_id: @mine.id, check: "check_bo", value: "0" }
    assert_match(/repassez-le d'abord/, flash[:alert])
    assert @mine.reload.check_bo

    post check_onboarding_en_cours_path, params: { assignment_id: @mine.id, check: "admin", value: "1" }
    assert_equal "Point de contrôle inconnu.", flash[:alert]
  end

  test "the page saves a check in JSON, without reloading, so the next one can be ticked straight after" do
    sign_in @am
    get onboarding_en_cours_path
    assert_select ".onboarding-checks[data-controller=onboarding-checks] [data-onboarding-checks-target=badge]"
    assert_select ".onboarding-check input[type=checkbox][data-action='onboarding-checks#toggle']"
    assert_select ".onboarding-check input[onchange]", count: 0

    assert_select ".onboarding-check label", text: "Intégration salariés"
    assert_select ".onboarding-check label", text: /Zendesk/, count: 0
    post check_onboarding_en_cours_path, params: { assignment_id: @mine.id, check: "check_employees", value: "1" }, as: :json
    assert_response :no_content
    assert @mine.reload.check_employees
    post check_onboarding_en_cours_path, params: { assignment_id: @mine.id, check: "check_zendesk", value: "1" }, as: :json
    assert_response :unprocessable_entity
    post check_onboarding_en_cours_path, params: { assignment_id: @mine.id, check: "admin", value: "1" }, as: :json
    assert_response :unprocessable_entity
    assert_equal "Point de contrôle inconnu.", response.parsed_body["error"]
  end

  test "an admin hands a card to another AM, and the Sales PRO board's assignment follows" do
    sign_in @am
    post reassign_onboarding_en_cours_path, params: { assignment_id: @mine.id, user_id: @other.id }
    assert_equal @am, @mine.reload.user, "an AM can't hand their deal over"

    sign_in @admin
    get onboarding_en_cours_path
    assert_select "select[aria-label='AM de Garage Beta'] option[selected]", text: "Claire AM"
    post reassign_onboarding_en_cours_path, params: { assignment_id: @mine.id, user_id: @other.id }
    assert_equal [ @other, @admin ], [ @mine.reload.user, @mine.assigned_by ]
    assert_equal @other, HubspotDealAssignment.find_by!(hubspot_deal_id: "12").user
    post reassign_onboarding_en_cours_path, params: { assignment_id: @mine.id, user_id: @reader.id }
    assert_equal @other, @mine.reload.user, "only an assignable AM"
    assert_nil @admin.poste
    post reassign_onboarding_en_cours_path, params: { assignment_id: @mine.id, user_id: @admin.id }
    assert_equal @other, @mine.reload.user, "never someone without a role"
    get onboarding_en_cours_path
    assert_select "select[aria-label='AM de Garage Beta'] option", text: "Admin Onb", count: 0
    post inbound_onboarding_en_cours_path, params: { deal_name: "Cabinet Zeta", user_id: @admin.id }, as: :json
    assert_not HubspotDealAssignment.exists?(deal_name: "Cabinet Zeta")

    sign_in @am
    get onboarding_en_cours_path
    assert_equal [], column("Onboarding à faire"), "no longer theirs"
  end

  test "an admin names the card's CSM, from the CSM team or the AMs, and can take it off" do
    csm = User.create!(email: "csm-onb@sidecare.com", name: "Chloé CSM", active: true, poste: User::POSTE_CSM, reader: true)
    sign_in @am
    post csm_onboarding_en_cours_path, params: { assignment_id: @mine.id, csm_id: csm.id }
    assert_nil @mine.reload.csm, "an AM doesn't name the CSM"
    get onboarding_en_cours_path
    assert_select ".onboarding-card-csm.is-empty", text: /À attribuer/

    sign_in @admin
    get onboarding_en_cours_path
    assert_select "select[aria-label='CSM de Garage Beta'] option", text: "Chloé CSM"
    assert_select "select[aria-label='CSM de Garage Beta'] option", text: "Claire AM"
    assert_select "select[aria-label='CSM de Garage Beta'] option", text: "Paul AM", count: 0
    post csm_onboarding_en_cours_path, params: { assignment_id: @mine.id, csm_id: @am.id }
    assert_equal @am, @mine.reload.csm, "an AM can be CSM too"
    post csm_onboarding_en_cours_path, params: { assignment_id: @mine.id, csm_id: csm.id }
    assert_equal csm, @mine.reload.csm
    assert_equal @am, @mine.user, "the AM stays"
    post csm_onboarding_en_cours_path, params: { assignment_id: @mine.id, csm_id: @other.id }
    assert_equal csm, @mine.reload.csm, "a KAM isn't a CSM"
    get onboarding_en_cours_path(q: "chloe")
    assert_equal [ "Garage Beta" ], column("Onboarding à faire"), "the search reads the CSM too"
    post csm_onboarding_en_cours_path, params: { assignment_id: @mine.id, csm_id: "" }
    assert_nil @mine.reload.csm

    @mine.update!(csm: csm)
    sign_in @am
    get onboarding_en_cours_path
    assert_select ".onboarding-card-csm", text: /Chloé CSM/
  end

  test "filters the cards by Date rdv and Date mail: with, without, or within a period" do
    @mine.update!(date_rdv: Date.new(2026, 12, 3), mail_sent_on: Date.new(2026, 12, 10))
    late = HubspotDealAssignment.create!(hubspot_deal_id: "17", deal_name: "Cabinet Zeta", user: @am, date_rdv: Date.new(2027, 1, 15))
    sign_in @admin
    names = -> { css_select(".kanban-card .onboarding-card-name strong").map { |n| n.text.strip }.sort }

    get onboarding_en_cours_path(rdv: "sans")
    assert_equal [ "Pharmacie Epsilon" ], names.call
    get onboarding_en_cours_path(rdv: "avec")
    assert_equal [ "Cabinet Zeta", "Garage Beta" ], names.call
    get onboarding_en_cours_path(rdv_du: "2026-12-01", rdv_au: "2026-12-31")
    assert_equal [ "Garage Beta" ], names.call
    assert_select ".date-filter .checklist-filter-toggle.active", text: /Date rdv du 01\/12 au 31\/12/
    get onboarding_en_cours_path(rdv_du: "2027-01-01")
    assert_equal [ late.deal_name ], names.call
    get onboarding_en_cours_path(mail: "sans")
    assert_equal [ "Cabinet Zeta", "Pharmacie Epsilon" ], names.call
    get onboarding_en_cours_path(mail_au: "2026-12-31", rdv: "avec")
    assert_equal [ "Garage Beta" ], names.call
    get onboarding_en_cours_path(rdv: "sans", rdv_du: "2026-12-01", mail_du: "pas une date")
    assert_equal [ "Pharmacie Epsilon" ], names.call, "a period means nothing for cards without the date; a bad date is ignored"
  end

  test "filters the cards by Date d'assignation, a period only, read in Paris" do
    @mine.update!(created_at: Time.utc(2026, 11, 20, 23, 30)) # 21/11 à 0h30 à Paris
    sign_in @admin
    names = -> { css_select(".kanban-card .onboarding-card-name strong").map { |n| n.text.strip }.sort }

    get onboarding_en_cours_path(assignation_du: "2026-11-21", assignation_au: "2026-11-21")
    assert_equal [ "Garage Beta" ], names.call
    assert_select ".date-filter .checklist-filter-toggle.active", text: /Date d'assignation du 21\/11 au 21\/11/
    get onboarding_en_cours_path(assignation_au: "2026-11-20")
    assert_equal [], names.call
    get onboarding_en_cours_path(assignation_du: "2026-11-22")
    assert_not_includes names.call, "Garage Beta"
  end

  test "a Date rdv read from the agenda says so, until the AM sets it by hand" do
    @mine.update!(date_rdv: Date.new(2026, 12, 8), date_rdv_from_calendar: true)
    sign_in @am
    get onboarding_en_cours_path
    assert_select ".onboarding-card-rdv-source", text: "via Google Agenda"
    post rdv_onboarding_en_cours_path, params: { assignment_id: @mine.id, date_rdv: "2026-12-09" }
    assert_not @mine.reload.date_rdv_from_calendar
    get onboarding_en_cours_path
    assert_select ".onboarding-card-rdv-source", count: 0
  end

  test "the card's AM or an admin sets its Date rdv, a lecteur reads it" do
    sign_in @am
    post rdv_onboarding_en_cours_path, params: { assignment_id: @mine.id, date_rdv: "2026-12-03" }
    assert_equal Date.new(2026, 12, 3), @mine.reload.date_rdv
    post rdv_onboarding_en_cours_path, params: { assignment_id: @theirs.id, date_rdv: "2026-12-03" }
    assert_nil @theirs.reload.date_rdv, "an AM dates only their own cards"
    post rdv_onboarding_en_cours_path, params: { assignment_id: @mine.id, date_rdv: "pas une date" }
    assert_equal Date.new(2026, 12, 3), @mine.reload.date_rdv
    get onboarding_en_cours_path
    assert_select "input[type=date][aria-label='Date rdv de Garage Beta'][value='2026-12-03']"

    sign_in @reader
    get onboarding_en_cours_path
    assert_select "small.onboarding-card-rdv", text: /03\/12\/2026/
    assert_select "small.onboarding-card-rdv.is-empty", text: /non programmée/
    post rdv_onboarding_en_cours_path, params: { assignment_id: @mine.id, date_rdv: "" }
    assert_equal Date.new(2026, 12, 3), @mine.reload.date_rdv

    sign_in @admin
    post rdv_onboarding_en_cours_path, params: { assignment_id: @mine.id, date_rdv: "" }
    assert_nil @mine.reload.date_rdv
  end

  test "a card late at its step is highlighted: over 5 business days in its column, or waiting for mails without their date" do
    travel_to Time.find_zone("Europe/Paris").local(2026, 12, 4, 10) do
      # Created on Fri 27/11: 5 business days gone by (30/11 to 04/12), not more.
      @mine.update_columns(created_at: Time.find_zone("Europe/Paris").local(2026, 11, 27, 9))
      # Moved to "Onboarding en cours" on Thu 26/11: 6 business days gone by.
      @theirs.update_columns(onboarding_at: Time.find_zone("Europe/Paris").local(2026, 11, 26, 9), created_at: 1.month.ago)
      waiting = HubspotDealAssignment.create!(hubspot_deal_id: "17", deal_name: "Cabinet Zeta", user: @am, date_rdv: Date.new(2026, 12, 1),
                                              onboarding_step: "Mail en attente")
      mailed = HubspotDealAssignment.create!(hubspot_deal_id: "18", deal_name: "Hôtel Delta", user: @am, date_rdv: Date.new(2026, 12, 1),
                                             onboarding_step: "Mail en attente", mail_sent_on: Date.new(2026, 12, 3))
      assert_equal [ false, true, true, false ], [ @mine, @theirs, waiting, mailed ].map(&:stalled?)
      assert @mine.stalled?(Date.new(2026, 12, 7))

      sign_in @admin
      get onboarding_en_cours_path
      assert_select ".kanban-card.is-stalled", count: 1
      assert_select ".kanban-column[data-step='Onboarding en cours'] .kanban-card.is-stalled", text: /Pharmacie Epsilon/
      # Only "Mail en attente" highlights a card without the date of its mails (the CSS reads the column).
      assert_select ".kanban-column[data-step='Mail en attente'] .kanban-card[data-mail-missing]", count: 1, text: /Cabinet Zeta/
    end
  end

  test "a card reaches Mail en attente or Onboarding fait only with its Date rdv, and keeps it there" do
    sign_in @am
    get onboarding_en_cours_path
    assert_select "form.onboarding-card-rdv.is-empty", text: /À compléter/
    post step_onboarding_en_cours_path, params: { assignment_id: @mine.id, step: "Mail en attente" }, as: :json
    assert_response :unprocessable_entity
    assert_match(/Renseignez la date du rdv d'onboarding/, response.parsed_body["error"])
    assert_equal "Onboarding à faire", @mine.reload.onboarding_step

    post rdv_onboarding_en_cours_path, params: { assignment_id: @mine.id, date_rdv: "2026-11-20" }
    post step_onboarding_en_cours_path, params: { assignment_id: @mine.id, step: "Mail en attente" }, as: :json
    assert_response :no_content
    post rdv_onboarding_en_cours_path, params: { assignment_id: @mine.id, date_rdv: "" }
    assert_match(/garde sa date de rdv/, flash[:alert])
    assert_equal Date.new(2026, 11, 20), @mine.reload.date_rdv
  end

  test "comments on a card: its AM and admins write, their author or an admin deletes, a lecteur reads" do
    sign_in @am
    post notes_onboarding_en_cours_path, params: { assignment_id: @mine.id, content: "  " }
    assert_equal 0, @mine.notes.count
    post notes_onboarding_en_cours_path, params: { assignment_id: @mine.id, content: "Client injoignable, relance lundi" }
    post notes_onboarding_en_cours_path, params: { assignment_id: @theirs.id, content: "Pas mon deal" }
    assert_equal [ 1, 0 ], [ @mine.notes.count, @theirs.notes.count ], "an AM comments only their own cards"
    note = @mine.notes.sole
    assert_equal @am, note.user

    sign_in @admin
    post notes_onboarding_en_cours_path, params: { assignment_id: @mine.id, content: "Vu avec le client" }
    get onboarding_en_cours_path
    assert_select ".onboarding-notes summary", text: /2 commentaires/
    assert_equal [ "Vu avec le client", "Client injoignable, relance lundi" ],
                 css_select(".onboarding-notes-list li p").map { |p| p.text.strip }, "newest first"

    sign_in @reader
    get onboarding_en_cours_path
    assert_select ".onboarding-notes-list li", count: 2
    assert_select ".onboarding-note-form", count: 0
    post notes_onboarding_en_cours_path, params: { assignment_id: @mine.id, content: "Lecteur" }
    delete note_onboarding_en_cours_path, params: { note_id: note.id }
    assert_equal 2, @mine.notes.count

    sign_in @other
    delete note_onboarding_en_cours_path, params: { note_id: note.id }
    assert OnboardingNote.exists?(note.id), "only its author or an admin"
    sign_in @am
    delete note_onboarding_en_cours_path, params: { note_id: note.id }
    assert_not OnboardingNote.exists?(note.id)
  end

  test "lists how many accounts each CSM can still take, after the cards they follow" do
    csm = User.create!(email: "csm2-onb@sidecare.com", name: "Chloé CSM", active: true, poste: User::POSTE_CSM, reader: true)
    User.create!(email: "uce-onb@sidecare.com", name: "Ugo Care", active: true, poste: User::POSTE_USER_CARE_EXPERT, reader: true)
    @mine.update!(csm: csm)
    @theirs.update!(csm: csm, onboarding_step: "Onboarding fait", date_rdv: Date.new(2026, 11, 2), **HubspotDealAssignment::CHECKS.keys.index_with(true))
    sign_in @admin
    get capacite_onboarding_path
    rows = css_select("#capacite-csm tbody tr").map { |tr| tr.css("td").map { |td| td.text.squish } }
    assert_includes rows, [ "Chloé CSM", "CSM", "50", "0", "50", "1", "1", "49" ], "a done card no longer counts"
    assert_includes rows, [ "Ugo Care", "User Care Expert", "40", "0", "40", "0", "0", "40" ]
    assert_includes rows, [ "Claire AM", "AM Small Market", "20", "0", "20", "0", "0", "20" ], "an AM has a CSM ceiling too"
    assert_not rows.any? { |r| r.first == "Paul AM" }, "a KAM takes no account as CSM"

    sign_in @am
    get capacite_onboarding_path
    assert_select "#capacite-csm", count: 0
  end

  test "a CSM hired ahead of their arrival reads the projection's recruit of the same name" do
    csm = User.create!(email: "csm2-onb@sidecare.com", name: "Chloé CSM", active: true, poste: User::POSTE_CSM, reader: true)
    future = User.create!(email: "tala-onb@sidecare.com", name: "Tala Future", active: true, poste: User::POSTE_CSM, reader: true)
    recruit = Projection::Recruit.create!(name: "Tala  future", suivi: "csm", role: "CSM")
    2.times do |i|
      BiAccount.create!(kind: "set", bi_id: 7100 + i, name: "Compte Tala #{i}", csm_email: csm.email, contracts_count: 1, synced_at: Time.current)
      Projection::Move.create!(suivi: "csm", kind: "set", bi_id: 7100 + i, action: "assign", recruit: recruit, original_am_email: csm.email)
    end
    @mine.update!(csm: future)
    sign_in @admin
    get capacite_onboarding_path
    rows = css_select("#capacite-csm tbody tr").map { |tr| tr.css("td").map { |td| td.text.squish } }
    assert_includes rows, [ "Tala Future", "CSM", "50", "2", "48", "1", "1", "47" ]
  end

  test "shows the TAKT of the remaining onboardings and each card's deadline, without HubSpot too" do
    sign_in @am
    get onboarding_en_cours_path
    assert_response :success
    assert_select "#takt [role=alert]", text: /HubSpot non configurée/
    assert_select ".onboarding-due", text: /À faire avant le/
    assert_select ".takt-settings", count: 0

    deal = Struct.new(:id, :stage_id, :close_date, :below_arr) do
      def excluded? = below_arr
    end
    # "96" is a GO whose estimated ARR is under its threshold: excluded on its own, it doesn't count.
    board = Struct.new(:deals, :go_stage_ids, :signed_stage_ids, :pending_stage_ids)
                  .new([ deal.new("99", "go", nil, false), deal.new("98", "attente", nil, false), deal.new("97", "attente", nil, false),
                         deal.new("96", "go", nil, true) ],
                       [ "go" ], [], [ "attente" ])
    configured = HubspotClient.method(:configured?)
    load = SalesProBoard.method(:load)
    HubspotClient.define_singleton_method(:configured?) { true }
    SalesProBoard.define_singleton_method(:load) { |**| board }
    get onboarding_en_cours_path
    assert_select "#takt [role=alert]", count: 0
    # 2 deals awaiting a decision at 48,6 % (0,972, rounded up to 1), 1 GO at 95 % (0,95 rounded up) and the 2 cards in
    # progress with an AM, though not on the board: 3,922, read 4.
    assert_select ".takt-figure", text: /Restant à onboarder\s*4\s*2 en attente de décision × 48,6 % = 1\s*· 1 GO × 95 % = 1\s*· 0 signé sans AM depuis le [\d\/]+\s*· 2 en cours avec un AM/
    assert_select ".takt-figure", text: /Attribuées à date\s*2 \/ \d+\s/
  ensure
    HubspotClient.define_singleton_method(:configured?, configured) if configured
    SalesProBoard.define_singleton_method(:load, load) if load
  end

  test "shows each HubSpot card's estimated ARR, read on HubSpot, and none without it" do
    hubspot = Object.new
    def hubspot.deal_arrs(ids)
      raise "every HubSpot card asked at once" unless ids == %w[12 16]

      { "12" => { "arr_total" => "12000", "arr_sante" => "8000", "arr_prevoyance" => "4000" }, "16" => { "arr_total" => nil } }
    end
    HubspotDealAssignment.create!(source: "inbound", deal_name: "Cabinet Inbound", user: @am, assigned_by: @admin)
    configured = HubspotClient.method(:configured?)
    load = SalesProBoard.method(:load)
    HubspotClient.define_singleton_method(:configured?) { true }
    HubspotClient.define_singleton_method(:new) { |**| hubspot }
    SalesProBoard.define_singleton_method(:load) { |**| raise HubspotClient::Error, "board indisponible" }
    sign_in @admin
    get onboarding_en_cours_path
    assert_select ".kanban-card", text: /Garage Beta.*ARR estimé 12 000 € \(Santé 8 000 € · Prévoyance 4 000 €\)/m
    assert_select ".kanban-card", text: /Pharmacie Epsilon.*ARR non estimé/m
    assert_select ".kanban-card .sales-pro-arr", { count: 2 }, "an Inbound card has no HubSpot deal, hence no ARR"

    def hubspot.deal_arrs(_ids) = raise(HubspotClient::Error, "HubSpot indisponible")
    get onboarding_en_cours_path
    assert_response :success
    assert_select ".kanban-card .sales-pro-arr", count: 0
  ensure
    HubspotClient.define_singleton_method(:configured?, configured) if configured
    HubspotClient.singleton_class.remove_method(:new) if HubspotClient.singleton_class.method_defined?(:new, false)
    SalesProBoard.define_singleton_method(:load, load) if load
  end

  test "a signed card shows the ARR ARR et primes retains for its group, as KAM Éligible, over the HubSpot estimate" do
    hubspot = Object.new
    def hubspot.deal_arrs(_ids) = { "12" => { "arr_total" => "12000", "arr_sante" => "8000", "arr_prevoyance" => "4000" },
                                    "16" => { "arr_total" => "900", "arr_sante" => "900" } }
    analytics = Object.new
    def analytics.arr_stats(_year) = ArrEtPrimesFixture.payload
    def analytics.health_tsa_rate = 0.1532
    links = Object.new
    def links.read(ids)
      raise "every HubSpot card asked at once" unless ids == %w[12 16]

      { "16" => [ 12 ], "12" => [ 404 ] }
    end
    stubbed = { HubspotClient => hubspot, AnalyticsClient => analytics, DealBoLinks => links }
    configured = [ HubspotClient, AnalyticsClient ].index_with { |k| k.method(:configured?) }
    load = SalesProBoard.method(:load)
    configured.each_key { |k| k.define_singleton_method(:configured?) { true } }
    stubbed.each { |k, fake| k.define_singleton_method(:new) { |**| fake } }
    SalesProBoard.define_singleton_method(:load) { |**| raise HubspotClient::Error, "board indisponible" }
    sign_in @admin
    get onboarding_en_cours_path
    assert_select ".kanban-card", text: /Pharmacie Epsilon.*ARR retenu 1 500 € \(Santé 1 000 € · Prévoyance 500 €\)/m
    assert_select ".kanban-card", text: /Garage Beta.*ARR estimé 12 000 €/m, message: "not on ARR et primes: the HubSpot estimate stays"

    def analytics.arr_stats(_year) = raise(AnalyticsClient::Error, "Analytics indisponible")
    get onboarding_en_cours_path
    assert_response :success
    assert_select ".kanban-card", text: /Pharmacie Epsilon.*ARR estimé 900 €/m
  ensure
    configured&.each { |k, m| k.define_singleton_method(:configured?, m) }
    stubbed&.each_key { |k| k.singleton_class.remove_method(:new) if k.singleton_class.method_defined?(:new, false) }
    SalesProBoard.define_singleton_method(:load, load) if load
  end

  test "an admin sets the onboarding delay, the deadline and the start of the count" do
    sign_in @am
    patch settings_onboarding_en_cours_path, params: { onboarding_delay_days: 3 }
    assert_equal 10, AppSetting.instance.onboarding_delay_days

    sign_in @admin
    get onboarding_en_cours_path
    assert_select ".takt-settings input[name=onboarding_delay_days][value='10']"
    patch settings_onboarding_en_cours_path, params: { onboarding_delay_days: 5, onboarding_deadline: "2027-01-15",
                                                      onboarding_signed_since: "2026-10-01", onboarding_go_conversion_rate: 80 }
    assert_redirected_to onboarding_en_cours_path
    setting = AppSetting.instance
    assert_equal [ 5, Date.new(2027, 1, 15), Date.new(2026, 10, 1), 80 ],
                 [ setting.onboarding_delay_days, setting.onboarding_deadline, setting.onboarding_signed_since,
                   setting.onboarding_go_conversion_rate ]
    patch settings_onboarding_en_cours_path, params: { onboarding_go_conversion_rate: 120 }
    assert_equal 80, AppSetting.instance.reload.onboarding_go_conversion_rate
    patch settings_onboarding_en_cours_path, params: { onboarding_delay_days: 0 }
    assert_equal 5, AppSetting.instance.reload.onboarding_delay_days

    get onboarding_en_cours_path
    assert_select ".takt-settings input[name=onboarding_rdv_lag_days][value='0']"
    patch settings_onboarding_en_cours_path, params: { onboarding_rdv_lag_days: 3, onboarding_mail_lag_days: 2 }
    assert_equal [ 3, 2 ], AppSetting.instance.reload.values_at(:onboarding_rdv_lag_days, :onboarding_mail_lag_days)
    patch settings_onboarding_en_cours_path, params: { onboarding_mail_lag_days: -1 }
    assert_equal 2, AppSetting.instance.reload.onboarding_mail_lag_days
  end

  test "counts each AM's onboardings to start or in progress" do
    HubspotDealAssignment.create!(hubspot_deal_id: "17", deal_name: "Cabinet Gamma", user: @am, onboarding_step: "Onboarding en cours")
    HubspotDealAssignment.create!(hubspot_deal_id: "18", deal_name: "Hôtel Delta", user: @other, onboarding_step: "Onboarding fait",
                                  date_rdv: Date.new(2026, 11, 2), **HubspotDealAssignment::CHECKS.keys.index_with(true))
    sign_in @admin
    get capacite_onboarding_path
    rows = css_select("#onboardings-par-am tbody tr").map { |tr| tr.css("td").map { |td| td.text.strip } }
    assert_equal [ [ "Claire AM", "AM", "1", "1", "2" ], [ "Paul AM", "KAM", "0", "1", "1" ] ], rows, "a done card doesn't count"
    assert_equal %w[1 2 3], css_select("#onboardings-par-am tfoot td.numeric").map { |td| td.text.strip }


    sign_in @am
    get capacite_onboarding_path
    assert_equal [ "Claire AM" ], css_select("#onboardings-par-am tbody td:first-child").map { |td| td.text.strip }
  end

  test "lists how many accounts each AM / KAM can still take, after their cards to onboard" do
    sign_in @admin
    get capacite_onboarding_path
    User.create!(email: "senior-onb@sidecare.com", name: "Sophie Senior", active: true, poste: User::POSTE_AM_SENIOR)
    User.create!(email: "tl-onb@sidecare.com", name: "Tom Lead", active: true, poste: User::POSTE_TL_AM)
    get capacite_onboarding_path
    rows = css_select("#capacite-am tbody tr").map { |tr| tr.css("td").first(8).map { |td| td.text.strip } }
    assert_includes rows, [ "Claire AM", "AM Small Market", "54", "0", "54", "1", "1", "53" ]
    assert_includes rows, [ "Paul AM", "KAM", "35", "0", "35", "1", "1", "34" ]
    assert_includes rows, [ "Sophie Senior", "AM Senior", "45", "0", "45", "0", "0", "45" ]
    assert_includes rows, [ "Tom Lead", "TL AM", "9", "0", "9", "0", "0", "9" ], "the team leads are listed too"

    sign_in @am
    get capacite_onboarding_path
    assert_equal [ "Claire AM" ], css_select("#capacite-am tbody tr td:first-child").map { |td| td.text.strip }, "an AM sees their own row"
  end

  test "shows each AM's projected ARR against the ARR expected of their tier, which admins change" do
    BiAccount.create!(kind: "set", bi_id: 9001, name: "Groupe Gamma", am_email: @am.email, contracts_count: 1,
                      arr: 450_000, synced_at: Time.current)
    User.create!(email: "tl2-onb@sidecare.com", name: "Tom Lead", active: true, poste: User::POSTE_TL_AM)
    arr_cells = -> { css_select("#capacite-am tbody tr").to_h { |tr| [ tr.css("td").first.text.strip, tr.css("td").drop(8).map { |td| td.text.squish } ] } }

    sign_in @reader
    get capacite_onboarding_path
    assert_equal [ "450 000 €", "AM Small Market", "400 000 €", "+50 000 €" ], arr_cells.call["Claire AM"]
    assert_equal [ "0 €", "KAM", "1 500 000 €", "-1 500 000 €" ], arr_cells.call["Paul AM"], "a KAM takes the KAM tier"
    assert_equal [ "0 €", "—", "—", "—" ], arr_cells.call["Tom Lead"], "a team lead has no tier"
    assert_select "#capacite-am form", count: 0
    patch arr_tiers_onboarding_en_cours_path, params: { tiers: { am_small: "500000" } }
    assert_equal({}, AppSetting.instance.arr_tiers, "a lecteur changes nothing")

    sign_in @admin
    patch arr_tiers_onboarding_en_cours_path, params: { tiers: { am_small: "500 000", kam: "1500000", am_mid: "" } }
    assert_equal({ "am_small" => 500_000 }, AppSetting.instance.reload.arr_tiers, "only the amounts changed from their default are kept")
    patch arr_tiers_onboarding_en_cours_path, params: { tiers: { am_small: "-1" } }
    assert_equal({ "am_small" => 500_000 }, AppSetting.instance.reload.arr_tiers)
    get capacite_onboarding_path
    assert_equal "-50 000 €", arr_cells.call["Claire AM"].last
    assert_select "input[aria-label='ARR attendu de Claire AM'][placeholder='500000']"

    patch arr_objective_onboarding_en_cours_path, params: { user_id: @other.id, arr_tier: "kam_senior" }
    patch arr_objective_onboarding_en_cours_path, params: { user_id: @am.id, expected_arr: "420000" }
    assert_equal [ "kam_senior", nil ], [ @other.reload.arr_tier, @other.expected_arr ]
    assert_equal [ nil, 420_000 ], [ @am.reload.arr_tier, @am.expected_arr ]
    patch arr_objective_onboarding_en_cours_path, params: { user_id: @am.id, arr_tier: "nope" }
    assert_nil @am.reload.arr_tier

    sign_in @reader
    get capacite_onboarding_path
    assert_equal [ "450 000 €", "AM Small Market", "420 000 €", "+30 000 €" ], arr_cells.call["Claire AM"], "their own amount wins over the tier's"
    assert_equal [ "0 €", "KAM Senior", "2 000 000 €", "-2 000 000 €" ], arr_cells.call["Paul AM"]

    sign_in @admin
    patch arr_objective_onboarding_en_cours_path, params: { user_id: @am.id, expected_arr: "" }
    assert_nil @am.reload.expected_arr, "blank goes back to the tier's amount"
  end

  test "a card whose signed account the projection already gives its AM counts once, among the projected accounts" do
    BiAccount.create!(kind: "set", bi_id: 2256, name: "Groupe Beta", am_email: @am.email, contracts_count: 2,
                      onboarding_contracts_count: 2, user_pro_ids: [ 501, 502 ], arr: 6_000, synced_at: Time.current)
    links = Object.new
    def links.read(_ids) = { "12" => [ 502 ], "16" => [ 501 ] }
    DealBoLinks.define_singleton_method(:new) { |**| links }
    sign_in @admin
    get capacite_onboarding_path
    rows = css_select("#capacite-am tbody tr").map { |tr| tr.css("td").first(8).map { |td| td.text.squish } }
    assert_includes rows, [ "Claire AM", "AM Small Market", "54", "1", "53", "1 dont 1 déjà dans les comptes projetés", "0", "53" ]
    assert_includes rows, [ "Paul AM", "KAM", "35", "0", "35", "1", "1", "34" ], "an account projected to another AM doesn't excuse the card"

    get projection_portefeuille_path
    assert_select ".badge", text: "En onboarding"
  ensure
    DealBoLinks.singleton_class.remove_method(:new) if DealBoLinks.singleton_class.method_defined?(:new, false)
  end

  test "an admin creates an Inbound card, which counts in the TAKT, and can delete it" do
    sign_in @am
    post inbound_onboarding_en_cours_path, params: { deal_name: "Boulangerie Inbound", user_id: @am.id }
    assert_equal 0, HubspotDealAssignment.inbound.count

    sign_in @admin
    post inbound_onboarding_en_cours_path, params: { deal_name: "  ", user_id: @am.id }
    assert_equal 0, HubspotDealAssignment.inbound.count
    post inbound_onboarding_en_cours_path, params: { deal_name: "Boulangerie Inbound", sales_name: "Salon", arr: "-5", user_id: @am.id }
    assert_equal 0, HubspotDealAssignment.inbound.count, "a negative ARR is refused"
    post inbound_onboarding_en_cours_path, params: { deal_name: "Boulangerie Inbound", sales_name: "Salon", arr: "7500", user_id: @am.id }
    card = HubspotDealAssignment.inbound.sole
    assert_equal [ "Boulangerie Inbound", "Salon", 7500, @am, @admin, nil, "Onboarding à faire" ],
                 [ card.deal_name, card.sales_name, card.arr, card.user, card.assigned_by, card.hubspot_deal_id, card.onboarding_step ]

    get onboarding_en_cours_path
    assert_equal [ "Boulangerie Inbound", "Garage Beta" ], column("Onboarding à faire")
    assert_select ".kanban-card .badge", text: "Inbound"
    assert_select ".onboarding-card-sales", text: /Source : Salon/
    assert_select ".kanban-card", text: /Boulangerie Inbound.*ARR 7 500 €/m
    assert_select ".inbound-new-panel input[name=arr]"

    get onboarding_en_cours_path(origins: [ "Inbound" ])
    assert_equal [ [ "Boulangerie Inbound" ], [] ], [ column("Onboarding à faire"), column("Onboarding en cours") ]
    get onboarding_en_cours_path(origins: [ "Outbound" ])
    assert_equal [ [ "Garage Beta" ], [ "Pharmacie Epsilon" ] ], [ column("Onboarding à faire"), column("Onboarding en cours") ]
    get onboarding_en_cours_path(origins: %w[Inbound Outbound])
    assert_equal [ "Boulangerie Inbound", "Garage Beta" ], column("Onboarding à faire")
    get onboarding_en_cours_path
    assert_select ".takt-figure", text: /1 Inbound/

    delete inbound_onboarding_en_cours_path, params: { assignment_id: @mine.id }
    assert HubspotDealAssignment.exists?(@mine.id), "a HubSpot deal isn't deleted here"
    delete inbound_onboarding_en_cours_path, params: { assignment_id: card.id }
    assert_not HubspotDealAssignment.exists?(card.id)
  end

  test "a lecteur sees every deal without moving any" do
    sign_in @reader
    get onboarding_en_cours_path
    assert_equal [ "Pharmacie Epsilon" ], column("Onboarding en cours")
    assert_select ".kanban-card[draggable]", count: 0
    post step_onboarding_en_cours_path, params: { assignment_id: @mine.id, step: "Onboarding fait" }, as: :json
    assert_equal "Onboarding à faire", @mine.reload.onboarding_step
  end

  test "a deal handed back to nobody leaves the board" do
    sign_in @admin
    post assign_pipeline_sales_pro_path, params: { deal_id: "12", user_id: "" }, as: :json
    get onboarding_en_cours_path
    assert_equal [], column("Onboarding à faire")
  end

  test "a card shows its AM, CSM, name and ARR; its other fields are folded in Détails" do
    @theirs.update!(source: "inbound", hubspot_deal_id: nil, arr: 12_000)
    sign_in @admin
    get onboarding_en_cours_path
    assert_select ".kanban-card > .onboarding-card-name strong", text: "Garage Beta"
    assert_select ".kanban-card > .onboarding-card-people .onboarding-card-am", count: 2
    assert_select ".kanban-card > .onboarding-card-people .onboarding-card-csm", count: 2
    assert_select ".kanban-card > .sales-pro-arr", text: /12 000/
    assert_select "details.onboarding-card-details .onboarding-card-am", count: 0
    assert_select ".kanban-card > details.onboarding-card-details:not([open]) .onboarding-checks", count: 2
    assert_select ".kanban-card > details.onboarding-card-details .onboarding-card-sales", count: 2
    assert_select ".kanban-card > .onboarding-checks", count: 0
  end

  test "the card's AM or an admin sets the day the mails were sent, a lecteur reads it" do
    sign_in @am
    post mail_onboarding_en_cours_path, params: { assignment_id: @mine.id, mail_sent_on: "2026-12-04" }
    assert_equal Date.new(2026, 12, 4), @mine.reload.mail_sent_on
    post mail_onboarding_en_cours_path, params: { assignment_id: @theirs.id, mail_sent_on: "2026-12-04" }
    assert_nil @theirs.reload.mail_sent_on, "an AM dates only their own cards"
    post mail_onboarding_en_cours_path, params: { assignment_id: @mine.id, mail_sent_on: "pas une date" }
    assert_equal Date.new(2026, 12, 4), @mine.reload.mail_sent_on
    get onboarding_en_cours_path
    assert_select "input[type=date][aria-label='Envoi des mails de Garage Beta'][value='2026-12-04']"

    sign_in @reader
    get onboarding_en_cours_path
    assert_select "small.onboarding-card-mail", text: /04\/12\/2026/
    post mail_onboarding_en_cours_path, params: { assignment_id: @mine.id, mail_sent_on: "" }
    assert_equal Date.new(2026, 12, 4), @mine.reload.mail_sent_on

    sign_in @admin
    post mail_onboarding_en_cours_path, params: { assignment_id: @mine.id, mail_sent_on: "" }
    assert_nil @mine.reload.mail_sent_on
  end

  test "TAKT par étape: admins only, each business day of the campaign by step, with an alert under the TAKT" do
    travel_to Time.find_zone("Europe/Paris").local(2026, 12, 2, 10) do
      AppSetting.instance.update!(onboarding_signed_since: Date.new(2026, 11, 28), onboarding_deadline: Date.new(2026, 12, 11))
      @mine.update_columns(created_at: Time.current)
      @theirs.update_columns(created_at: 1.day.ago, date_rdv: Date.new(2026, 12, 5), mail_sent_on: Date.new(2026, 11, 20))

      sign_in @am
      get onboarding_en_cours_path
      assert_select ".page-tabs", count: 0
      get takt_onboarding_en_cours_path
      assert_redirected_to onboarding_en_cours_path

      sign_in @admin
      get onboarding_en_cours_path
      assert_select ".page-tabs a[href=?]", takt_onboarding_en_cours_path
      get takt_onboarding_en_cours_path
      assert_response :success
      # 2 cards left over the 8 business days to the deadline: 0,25 a day, rounded up to 1.
      assert_select ".takt-stages-target strong", text: "1"
      # The days gone by are hidden by default, from today on only, but still count in the summary.
      assert_select "#takt-attribution .kanban-column", count: 8
      assert_select "#takt-attribution .kanban-column[data-day='2026-12-01']", count: 0
      assert_select "#takt-attribution .kanban-column[data-day='2026-12-02'].is-today"
      # The campaign's 2 cards spread over its 10 business days, 3 of them gone by today: 0,6 expected, rounded to 1.
      assert_select ".takt-stages-totals li", text: /Envoi des mails\s+0 \/ 1 attendus/
      assert_select ".takt-past-toggle a[href=?]", takt_onboarding_en_cours_path(passes: 1), text: /Afficher les 2 jours passés/

      get takt_onboarding_en_cours_path(passes: 1)
      assert_select ".takt-past-toggle a[href=?]", takt_onboarding_en_cours_path, text: /Masquer les jours passés/
      # From Saturday 28/11 (counted from Monday 30/11) to Friday 11/12: 10 business days, for each of the 3 steps.
      assert_select "#takt-attribution .kanban-column", count: 10
      assert_select "#takt-attribution .kanban-column[data-day='2026-11-30'].is-under .takt-day-alert", text: /1 sous le TAKT/
      assert_select "#takt-attribution .kanban-column[data-day='2026-12-01']:not(.is-under) .takt-day-card", text: /Pharmacie Epsilon/
      assert_select "#takt-attribution .kanban-column[data-day='2026-12-02'].is-today:not(.is-under) .takt-day-card", text: /Garage Beta/
      # The days to come are never under the TAKT; a Saturday appointment counts on the Monday after.
      assert_select "#takt-attribution .kanban-column[data-day='2026-12-03']:not(.is-under)"
      assert_select "#takt-rdv .kanban-column[data-day='2026-12-07'] .takt-day-card", text: /Pharmacie Epsilon/
      assert_select "#takt-rdv .kanban-column.is-under", count: 3
      # Mails sent before the campaign fall in no column.
      assert_select "#takt-mails .takt-day-card", count: 0
      assert_select "#takt-mails .takt-stage-hint", text: /1 deal daté hors de la période/
      # The campaign's 2 cards spread over its 10 business days, 3 of them gone by today: 0,6 expected, rounded to 1.
      assert_select ".takt-stages-totals li", text: /Envoi des mails\s+0 \/ 1 attendus/

      # Appointments 2 business days after attribution, mails 1 more: same TAKT, expected shifted by the lags.
      AppSetting.instance.update!(onboarding_rdv_lag_days: 2, onboarding_mail_lag_days: 1)
      get takt_onboarding_en_cours_path(passes: 1)
      assert_select ".takt-stages-target strong", text: "1"
      assert_select ".takt-stages-totals li", text: /Attribution des deals\s+2 \/ 1 attendus/
      # Rdv: 1 business day gone by at J-2 (0,2 expected); mails: none at J-3.
      assert_select ".takt-stages-totals li", text: /Onboarding par jour\s+0 \/ 0 attendus\s+J\+2/
      assert_select ".takt-stages-totals li", text: /Envoi des mails\s+0 \/ 0 attendus\s+J\+3/
      # The first days of the campaign, before a card can reach the step, are never under the TAKT.
      assert_select "#takt-rdv .kanban-column.is-under", count: 1
      assert_select "#takt-rdv .kanban-column[data-day='2026-12-02'].is-under"
      assert_select "#takt-mails .kanban-column.is-under", count: 0
    end
  end
end
