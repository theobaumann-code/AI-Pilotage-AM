# "Onboarding en cours": the HubSpot deals handed to an AM in "Suivi de l'onboarding > Pipeline Sales PRO", as a Kanban
# of their onboarding (HubspotDealAssignment::ONBOARDING_STEPS), each card with its checks to tick
# (HubspotDealAssignment::CHECKS) before it can be done. An AM sees, ticks and moves only their own deals; an admin
# every AM's, with the Équipe and AM filters, and can hand a deal to another AM - the same assignment as the Sales PRO
# board's -, and name its CSM; a lecteur sees every AM's without changing anything. Each card keeps a log of comments.
# Above the board, the TAKT of every remaining onboarding (OnboardingTakt), whose delay, deadline, start of count and GO
# conversion rate admins set here; below it, how many accounts each AM / KAM, then each CSM, can still take according
# to the AM and CSM projections of "Attribution portefeuille". Admins also create here the cards of the Inbound
class OnboardingEnCoursController < ApplicationController
  before_action :set_assignment, only: [ :step, :check, :reassign, :assign_csm, :schedule, :create_note ]

  def show
    @every_am = every_am?
    scope = HubspotDealAssignment.includes(:user, :onboarding_by, :csm, notes: :user)
    scope = scope.where(user: current_user) unless @every_am
    assignments = scope.to_a
    @role_options = [ User::TEAM_AM, User::POSTE_KAM, User::NO_ROLE_LABEL ]
    @am_options = assignments.map { |a| a.user.name }.uniq.sort_by { |n| fold(n) }
    @roles = @every_am ? Array(params[:roles]).map(&:to_s).compact_blank : []
    @ams = @every_am ? Array(params[:ams]).map(&:to_s).compact_blank : []
    @origins = Array(params[:origins]).map(&:to_s) & HubspotDealAssignment::ORIGINS
    @q = params[:q].to_s.strip
    words = fold(@q).split
    shown = assignments.select do |a|
      (@roles.empty? || @roles.include?(a.user.team_label)) && (@ams.empty? || @ams.include?(a.user.name)) &&
        (@origins.empty? || @origins.include?(a.origin)) &&
        (words.empty? || words.all? { |w| fold("#{a.deal_name} #{a.sales_name} #{a.user.name} #{a.csm&.name}").include?(w) })
    end
    @columns = shown.sort_by { |a| fold(a.deal_name) }.group_by(&:onboarding_step)
    load_per_am(shown)
    if current_user.privileged?
      @assignable = User.onboardable.order(:name)
      @csm_assignable = User.csm_assignable.order(:name)
    end
    load_takt
    load_arrs(shown)
    load_capacity
  end

  # A card for an Inbound account (admins): its company, its source or sales, its ARR if known, and its AM; then onboarded
  # like the others.
  def create_inbound
    return respond(false, "Réservé aux administrateurs.") unless current_user.privileged?

    user = User.onboardable.find_by(id: params[:user_id])
    return respond(false, "Choisissez l'AM de la carte.") unless user

    card = HubspotDealAssignment.new(source: "inbound", deal_name: params[:deal_name].to_s.strip.presence,
                                     sales_name: params[:sales_name].to_s.strip.presence, arr: params[:arr].to_s.strip.presence,
                                     user: user, assigned_by: current_user)
    if card.save
      respond(true, "Carte Inbound « #{card.deal_name} » créée pour #{user.name}.")
    else
      respond(false, card.errors.full_messages.to_sentence)
    end
  end

  # Deletes an Inbound card created by mistake (admins). HubSpot deals are handed back from the Sales PRO board instead.
  def destroy_inbound
    card = HubspotDealAssignment.inbound.find_by(id: params[:assignment_id])
    return respond(false, "Carte introuvable.") unless card && current_user.privileged?

    card.destroy!
    respond(true, "Carte « #{card.deal_name} » supprimée.")
  end

  # The TAKT's settings (admins): onboarding delay in business days, deadline, start of the signed deals' count.
  def settings
    return respond(false, "Réservé aux administrateurs.") unless current_user.privileged?

    setting = AppSetting.instance
    if setting.update(params.permit(:onboarding_delay_days, :onboarding_deadline, :onboarding_signed_since, :onboarding_go_conversion_rate,
                                 :onboarding_pending_conversion_rate))
      redirect_to onboarding_en_cours_path(request.query_parameters), notice: "Paramètres du TAKT enregistrés."
    else
      redirect_to onboarding_en_cours_path, alert: setting.errors.full_messages.to_sentence
    end
  end

  # The default amount of each ARR tier (admins), in whole euros. One left blank goes back to its default.
  def arr_tiers
    return respond(false, "Réservé aux administrateurs.") unless current_user.privileged?

    raw = params.fetch(:tiers, {}).permit(*ArrTier::KEYS).to_h
    amounts = raw.filter_map do |key, value|
      value = value.to_s.delete("   ").presence
      next unless value

      amount = Integer(value, exception: false)
      return respond(false, "Montant invalide pour le palier #{ArrTier.label(key)}.") unless amount && amount >= 0

      [ key, amount ] unless amount == ArrTier::DEFAULT_AMOUNTS[key]
    end.to_h
    setting = AppSetting.instance
    if setting.update(arr_tiers: amounts)
      respond(true, "Paliers d'ARR attendus enregistrés.")
    else
      respond(false, setting.errors.full_messages.to_sentence)
    end
  end

  # One person's ARR objective (admins): their tier (`arr_tier`, blank: their role's) or their own amount
  # (`expected_arr`, blank: their tier's), whichever is sent.
  def arr_objective
    return respond(false, "Réservé aux administrateurs.") unless current_user.privileged?

    user = User.find_by(id: params[:user_id])
    return respond(false, "Personne introuvable.") unless user

    attributes = {}
    attributes[:arr_tier] = params[:arr_tier].presence if params.key?(:arr_tier)
    if params.key?(:expected_arr)
      value = params[:expected_arr].to_s.delete("   ").presence
      amount = value && Integer(value, exception: false)
      return respond(false, "ARR attendu invalide.") if value && (amount.nil? || amount.negative?)

      attributes[:expected_arr] = amount
    end
    if user.update(attributes)
      expected = user.expected_arr_amount
      respond(true, expected ? "ARR attendu de #{user.name} : #{ActiveSupport::NumberHelper.number_to_delimited(expected.to_i, delimiter: " ")} €." : "#{user.name} n'a plus d'ARR attendu.")
    else
      respond(false, user.errors.full_messages.to_sentence)
    end
  end

  # Moves a deal to another onboarding step: JSON from a dropped card (the page stays as it is), a redirect otherwise.
  # "Onboarding fait" is refused until every check is ticked.
  def step
    save(onboarding_step: params[:step].to_s, onboarding_by: current_user, onboarding_at: Time.current) do |a|
      "#{a.deal_name || "Le deal"} : #{a.onboarding_step}."
    end
  end

  # Ticks or unticks one check of the card.
  def check
    key = params[:check].to_s.to_sym
    return respond(false, "Point de contrôle inconnu.") unless HubspotDealAssignment::CHECKS.key?(key)

    save(key => ActiveModel::Type::Boolean.new.cast(params[:value]) || false) { nil }
  end

  # Hands the deal to another AM (admins): the Sales PRO board shows the same AM.
  def reassign
    return respond(false, "Réservé aux administrateurs.") unless current_user.privileged?

    user = User.onboardable.find_by(id: params[:user_id])
    return respond(false, "AM introuvable.") unless user

    save(user: user, assigned_by: current_user) { |a| "#{a.deal_name || "Le deal"} attribué à #{user.name}." }
  end

  # Names the card's CSM, beside its AM, or takes it off (admins). Blank: no CSM.
  def assign_csm
    return respond(false, "Réservé aux administrateurs.") unless current_user.privileged?

    csm = params[:csm_id].presence && User.csm_assignable.find_by(id: params[:csm_id])
    return respond(false, "CSM introuvable.") if params[:csm_id].present? && csm.nil?

    save(csm: csm) { |a| csm ? "#{a.deal_name || "Le deal"} suivi par #{csm.name} (CSM)." : "#{a.deal_name || "Le deal"} n'a plus de CSM." }
  end

  # Sets the date of the card's onboarding appointment ("Date rdv"), or takes it off (blank): its AM or an admin.
  def schedule
    raw = params[:date_rdv].to_s.strip
    date = raw.presence && (Date.iso8601(raw) rescue nil)
    return respond(false, "Date de rendez-vous invalide.") if raw.present? && date.nil?

    save(date_rdv: date) do |a|
      date ? "#{a.deal_name || "Le deal"} : rendez-vous le #{l(date, format: "%d/%m/%Y")}." : "#{a.deal_name || "Le deal"} n'a plus de date de rendez-vous."
    end
  end

  # Adds a comment to the card: whoever may change it (its AM, an admin), not a lecteur.
  def create_note
    note = @assignment.notes.build(user: current_user, content: params[:content].to_s.strip)
    note.save ? respond(true, "Commentaire ajouté.") : respond(false, note.errors.full_messages.to_sentence)
  end

  # Deletes a comment: its own author, or an admin.
  def destroy_note
    note = OnboardingNote.find_by(id: params[:note_id])
    return respond(false, "Commentaire introuvable.") unless note
    return respond(false, "Vous ne pouvez supprimer que vos propres commentaires.") unless current_user.privileged? || note.user_id == current_user.id

    note.destroy!
    respond(true, "Commentaire supprimé.")
  end

  private

  # Every deal counts, whoever sees the page: the TAKT is global. Without HubSpot, the deadlines of the cards still show.
  def load_takt
    @setting = AppSetting.instance
    all = HubspotDealAssignment.all.to_a
    excluded = HubspotDealExclusion.set_aside.pluck(:hubspot_deal_id)
    board = SalesProBoard.load(closed_since: @setting.onboarding_signed_since) if HubspotClient.configured?
    # The deals excluded by their estimated ARR as well, as on the Sales PRO board.
    excluded |= board.deals.select(&:excluded?).map(&:id) if board
    @takt = OnboardingTakt.new(setting: @setting, board: board || EmptyBoard.new, assignments: all, excluded_ids: excluded)
    @late_count = all.count { |a| @takt.late?(a) }
    @takt_error = "Connexion à HubSpot non configurée : les onboardings restants ne peuvent pas être comptés." unless board
  rescue HubspotClient::Error => error
    @takt = OnboardingTakt.new(setting: @setting, board: EmptyBoard.new, assignments: all, excluded_ids: excluded)
    @late_count = all.count { |a| @takt.late?(a) }
    @takt_error = "HubSpot illisible, les onboardings restants ne peuvent pas être comptés (#{error.message})."
  end

  # { HubSpot deal id => DealArr } for the HubSpot cards shown: the ARR "ARR et primes" retains for the account's signed
  # contracts of the year, as "KAM Éligible" shows it (retained_arrs); otherwise the ARR estimated on HubSpot, read like
  # the Sales PRO board's and cached as long. Without either, the cards show no ARR.
  def load_arrs(cards)
    ids = cards.filter_map(&:hubspot_deal_id).uniq.sort
    return if ids.empty?

    estimated = hubspot_arrs(ids)
    retained = retained_arrs(ids)
    @arrs = (estimated || {}).merge(retained) unless estimated.nil? && retained.empty?
  end

  def hubspot_arrs(ids)
    return unless HubspotClient.configured?

    raw = Rails.cache.fetch([ "hubspot-deal-arrs-v1", Digest::SHA256.hexdigest(ids.join(",")) ], expires_in: SalesProBoard::CACHE_TTL) do
      HubspotClient.new.deal_arrs(ids)
    end
    raw.transform_values { |properties| DealArr.from(properties) }
  rescue HubspotClient::Error
    nil
  end

  # The deals' BO records (DealBoLinks), then their groups' ARR on Analytics' "ARR et primes" of the current year
  # (ArrEtPrimes.group_arr); only the deals found there. Empty without Analytics, or when it or the BI can't be read.
  def retained_arrs(ids)
    return {} unless AnalyticsClient.configured?

    links = DealBoLinks.new.read(ids)
    return {} if links.empty?

    client = AnalyticsClient.new(email: current_user.email)
    year = ArrEtPrimes.years.first
    payload = client.arr_stats(year)
    tsa = begin
      client.health_tsa_rate
    rescue AnalyticsClient::Error
      nil
    end
    links.filter_map do |deal_id, user_pro_ids|
      arr = ArrEtPrimes.group_arr(payload, user_pro_ids, year: year, health_tsa_rate: tsa)
      [ deal_id, arr ] if arr
    end.to_h
  rescue AnalyticsClient::Error, BigQueryClient::QueryError
    {}
  end

  # The people who take new accounts: the three AM roles, the KAMs and the team leads.
  CAPACITY_POSTES = [ *User::POSTES_AM, *User::POSTES_KAM, User::POSTE_TL_AM, User::POSTE_TL_CSM ].freeze

  # How many of the cards shown (same filters as the board) each AM has to start or has in progress; the AMs with
  # neither are left out. Most loaded first.
  def load_per_am(shown)
    to_start, in_progress = HubspotDealAssignment::ONBOARDING_STEPS.first(2)
    @per_am = shown.select { |a| a.onboarding_step.in?([ to_start, in_progress ]) }.group_by(&:user).map do |user, cards|
      steps = cards.map(&:onboarding_step)
      { user: user, to_start: steps.count(to_start), in_progress: steps.count(in_progress), total: cards.size }
    end.sort_by { |row| [ -row[:total], fold(row[:user].name) ] }
  end

  # Per AM / KAM / team lead: the accounts the AM projection still lets them take, less their cards not yet onboarded (accounts they
  # are about to carry). An AM sees their own row.
  # A card whose account the projection already gives its AM (an account signed is in the BO, hence in the
  # projection, long before its onboarding is done) is counted once, among the projected accounts: it is left out of
  # the cards to add (onboarding) and shown apart (projected_cards).
  # The same for the CSM side (CSM_CAPACITY_POSTES), from the CSM projection and the cards' CSM (a card without CSM
  # weighs on nobody's). Shown to those who see every card.
  def load_capacity
    @open_cards = HubspotDealAssignment.where.not(onboarding_step: HubspotDealAssignment::DONE_STEP).to_a
    accounts = BiAccount.active.to_a
    @arr_tier_amounts = ArrTier.amounts(@setting || AppSetting.instance)
    @capacity = capacity_rows(PortfolioSuivi.new("am"), @open_cards, accounts, CAPACITY_POSTES, :user_id)
    @csm_capacity = capacity_rows(PortfolioSuivi.new("csm"), @open_cards, accounts, CSM_CAPACITY_POSTES, :csm_id) if @every_am
  end

  # Who takes new accounts as CSM: the CSM team, and the AMs and the AM team lead, who also follow a few accounts as
  # CSM (User::CSM_PORTFOLIO_ROLES, ceiling User::CSM_ACCOUNT_LIMITS). Never a KAM, whose CSM ceiling is 0.
  CSM_CAPACITY_POSTES = [ *User::POSTES_CSM_TEAM, *User::POSTES_AM, User::POSTE_TL_AM ].freeze

  # One row per person of `postes` in the `suivi` projection; `holder` is the card's column naming them (user_id for
  # the AM, csm_id for the CSM).
  def capacity_rows(suivi, cards, accounts, postes, holder)
    projection = PortfolioProjection.new(suivi: suivi, active_accounts: accounts)
    cards = cards.select { |c| c.public_send(holder) }
    projected = projected_cards(cards, projection, holder)
    pending = cards.reject { |c| projected.include?(c.id) }.group_by(&holder).transform_values(&:size)
    already = cards.select { |c| projected.include?(c.id) }.group_by(&holder).transform_values(&:size)
    rows = projection.rows.select do |r|
      user = r[:holder].user
      user && !r[:holder].departing && user.poste.in?(postes) && (@every_am || user == current_user)
    end
    rows.map do |r|
      user = r[:holder].user
      expected = user.expected_arr_amount(@arr_tier_amounts)
      { user: user, role: user.poste, limit: r[:limit], comptes: r[:comptes], remaining: r[:remaining],
        onboarding: pending[user.id].to_i, projected_cards: already[user.id].to_i,
        available: r[:remaining].to_i - pending[user.id].to_i,
        # The ARR of the accounts projected, against the ARR expected of them (ArrTier) - read on the AM side only.
        arr: r[:arr].to_f.round, tier: user.effective_arr_tier, expected: expected&.to_i,
        gap: expected && r[:arr].to_f.round - expected.to_i }
    end.sort_by { |row| [ -row[:available], fold(row[:user].name) ] }
  end

  # Ids of the HubSpot cards whose BO account (DealBoLinks: the deal's user pros, within an account's user_pro_ids)
  # the projection already puts in the portfolio of the card's `holder` (its AM, or its CSM). Empty when the BI can't
  # be read: every card then counts.
  def projected_cards(cards, projection, holder)
    entries_by_user_pro = projection.entries.each_with_object({}) do |entry, by_id|
      entry.account.user_pro_ids.each { |id| by_id[id] = entry }
    end
    ids = cards.filter_map(&:hubspot_deal_id).uniq.sort
    return Set.new if ids.empty? || entries_by_user_pro.empty?

    links = open_cards_bo_links
    cards.select do |card|
      links.fetch(card.hubspot_deal_id.to_s, []).any? { |id| entries_by_user_pro[id]&.key == "user:#{card.public_send(holder)}" }
    end.to_set(&:id)
  end

  # DealBoLinks of every card not done (@open_cards), read once for both projections; empty when the BI can't be read.
  def open_cards_bo_links
    @open_cards_bo_links ||= begin
      DealBoLinks.new.read(@open_cards.filter_map(&:hubspot_deal_id).uniq.sort)
    rescue BigQueryClient::QueryError
      {}
    end
  end

  EmptyBoard = Struct.new(:deals, :go_stage_ids, :signed_stage_ids, :pending_stage_ids) do
    def initialize = super([], [], [], [])
  end

  def every_am?
    current_user.privileged? || current_user.read_only?
  end

  # An AM only reaches their own deals; a lecteur none (their writes are also refused upstream).
  def set_assignment
    @assignment = HubspotDealAssignment.find_by(id: params[:assignment_id])
    return if @assignment && !current_user.read_only? && (current_user.privileged? || @assignment.user_id == current_user.id)

    respond(false, "Deal introuvable.")
  end

  def save(attributes)
    if @assignment.update(attributes)
      respond(true, yield(@assignment))
    else
      respond(false, @assignment.errors.full_messages.to_sentence)
    end
  end

  def fold(text)
    I18n.transliterate(text.to_s).downcase
  end

  def respond(ok, message)
    respond_to do |format|
      format.json { ok ? head(:no_content) : render(json: { error: message }, status: :unprocessable_entity) }
      format.any do
        flash_options = message ? { (ok ? :notice : :alert) => message } : {}
        redirect_back_or_to onboarding_en_cours_path(request.query_parameters), **flash_options
      end
    end
  end
end
