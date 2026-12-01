# "Attribution des onboarding > Capacité": how many cards each AM has to start or in progress, and how many accounts
# each AM / KAM / team lead, then each CSM, can still take according to the AM and CSM projections of "Attribution
# portefeuille". Expects `@every_am` (true: every person's rows; false: the signed-in person's own).
module OnboardingCapacity
  extend ActiveSupport::Concern

  # The people who take new accounts: the three AM roles, the KAMs and the team leads.
  CAPACITY_POSTES = [ *User::POSTES_AM, *User::POSTES_KAM, User::POSTE_TL_AM, User::POSTE_TL_CSM ].freeze

  # Who takes new accounts as CSM: the CSM team, and the AMs and the AM team lead, who also follow a few accounts as
  # CSM (User::CSM_PORTFOLIO_ROLES, ceiling User::CSM_ACCOUNT_LIMITS). Never a KAM, whose CSM ceiling is 0.
  CSM_CAPACITY_POSTES = [ *User::POSTES_CSM_TEAM, *User::POSTES_AM, User::POSTE_TL_AM ].freeze

  private

  # How many of `cards` each AM has to start or has in progress; the AMs with neither are left out. Most loaded first.
  def load_per_am(cards)
    to_start, in_progress = HubspotDealAssignment::ONBOARDING_STEPS.first(2)
    @per_am = cards.select { |a| a.onboarding_step.in?([ to_start, in_progress ]) }.group_by(&:user).map do |user, held|
      steps = held.map(&:onboarding_step)
      { user: user, to_start: steps.count(to_start), in_progress: steps.count(in_progress), total: held.size }
    end.sort_by { |row| [ -row[:total], capacity_fold(row[:user].name) ] }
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
    @arr_tier_amounts = ArrTier.amounts(AppSetting.instance)
    @capacity = capacity_rows(PortfolioSuivi.new("am"), @open_cards, accounts, CAPACITY_POSTES, :user_id)
    @csm_capacity = capacity_rows(PortfolioSuivi.new("csm"), @open_cards, accounts, CSM_CAPACITY_POSTES, :csm_id) if @every_am
  end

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
    end.sort_by { |row| [ -row[:available], capacity_fold(row[:user].name) ] }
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

  def capacity_fold(text)
    I18n.transliterate(text.to_s).downcase
  end
end
