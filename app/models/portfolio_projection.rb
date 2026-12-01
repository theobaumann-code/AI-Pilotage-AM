# Next campaign's portfolios as the BO has them (bi_accounts) with the projection's what-ifs applied on top
# (Projection::Departure / Recruit / Move). Every account with an active contract that has an AM in the BO, sits in
# "Comptes sans AM", or carries a move is an Entry, with its BO holder and its projected holder; every person who
# holds - or could hold - a portfolio is a Holder, with their real and projected load.
#
# Holder keys: "user:<id>", "recruit:<id>", "team:<id>", "hors:<email>" (a BO AM unknown to the app). Projected-only places:
# RESERVE (to reassign: taken off someone, or left by an AM who is leaving), DROP (no longer followed), and NONE
# (no AM in the BO and none given in the projection - the "Comptes sans AM" list).
#
# One projection per suivi (PortfolioSuivi): the AM one above, and the CSM one, built the same way from each account's
# CSM in the BO, with its own departures, recruits, teams and moves ("AM" then reads "CSM" throughout).
class PortfolioProjection
  RESERVE = "reserve".freeze
  DROP = "drop".freeze
  NONE = "none".freeze
  # Terminated in the projection: the client is expected to leave, so the account is taken out of the study -
  # no portfolio, reserve or "Comptes sans AM" counts it any more (unlike DROP, a client kept without an AM).
  # A termination is shared by both suivis: an account terminated in the AM projection is terminated in the CSM one
  # too, and the other way round (see .terminated_keys), and undoing it on either side undoes it on both.
  TERMINATED = "terminate".freeze
  PLACE_LABELS = { RESERVE => "À réattribuer", DROP => "Non accompagné", NONE => "Sans AM", TERMINATED => "Résilié" }.freeze
  PLACE_KEYS = PLACE_LABELS.keys.freeze

  Holder = Struct.new(:key, :name, :role, :limit, :user, :recruit, :team, :departing, keyword_init: true) do
    def recruit?
      recruit.present?
    end

    def team?
      team.present?
    end

    # A leaving AM keeps no capacity in the projection; a team has no ceiling (nil).
    def projected_limit
      departing ? 0 : limit
    end
  end

  Entry = Struct.new(:account, :bo_key, :key, :move, :status, keyword_init: true) do
    def account_key
      "#{account.kind}:#{account.bi_id}"
    end

    def moved?
      key != bo_key
    end
  end

  class Error < StandardError; end

  attr_reader :entries, :holders, :orphan_moves, :suivi, :active_accounts

  # active_accounts: BiAccount.active, already loaded by another projection (the other suivi's), to read it once.
  def initialize(suivi: PortfolioSuivi.new("am"), active_accounts: nil)
    @suivi = suivi
    @place_labels = PLACE_LABELS.merge(NONE => "Sans #{suivi.label}")
    @departing_ids = Projection::Departure.for_suivi(suivi).pluck(:user_id).to_set
    @users = suivi.users.order(:name).to_a
    @users_by_email = @users.index_by { |u| u.email.downcase }
    @recruits = Projection::Recruit.for_suivi(suivi).order(:name).to_a
    @teams = Projection::Team.for_suivi(suivi).order(:name).to_a
    moves = Projection::Move.for_suivi(suivi).includes(:user).index_by(&:key)
    @terminated_keys = self.class.terminated_keys

    sans_am_ids = BiAccount.sans_holder(suivi).pluck(:id).to_set
    @active_accounts = active_accounts || BiAccount.active.to_a
    accounts = @active_accounts.select do |a|
      holder_email(a).present? || sans_am_ids.include?(a.id) || moves.key?(key_of(a)) || @terminated_keys.include?(key_of(a))
    end
    @entries = accounts.map { |account| build_entry(account, moves.delete(key_of(account))) }
    @orphan_moves = moves.values
    @holders = build_holders
  end

  def self.key_of(account)
    "#{account.kind}:#{account.bi_id}"
  end

  def key_of(account)
    self.class.key_of(account)
  end

  # Accounts ("kind:bi_id") terminated in either suivi's projection - terminated in both.
  def self.terminated_keys
    Projection::Move.where(action: TERMINATED).pluck(:kind, :bi_id).to_set { |kind, bi_id| "#{kind}:#{bi_id}" }
  end

  def holder(key)
    @holders_by_key ||= @holders.index_by(&:key)
    @holders_by_key[key]
  end

  # The name a holder key or place shows under.
  def label(key)
    @place_labels[key] || holder(key)&.name || key.to_s.delete_prefix("hors:")
  end

  # Where an account stands in this projection, by its key ("kind:bi_id"): { bo:, projected: } labels, "Sans AM" (or
  # "Sans CSM") for an account it doesn't track. What the other suivi's projection shows beside each account.
  def labels_of(account_key)
    @entries_by_account_key ||= @entries.index_by(&:account_key)
    entry = @entries_by_account_key[account_key]
    { bo: label(entry ? entry.bo_key : NONE), projected: label(entry ? entry.key : NONE) }
  end

  # Accounts in someone's portfolio, the reserve, dropped or terminated - everything but the still-unassigned ones.
  def tracked_entries
    @entries.reject { |e| e.key == NONE }
  end

  # The "Comptes sans AM" list as the projection leaves it: unassigned in the BO and not given to anyone yet.
  def sans_am_entries
    @entries.select { |e| e.key == NONE }
  end

  # Who can be given accounts: real people still there, the teams, and - for accounts that already have an AM -
  # recruits.
  def assignable_holders(recruits: true)
    @holders.select { |h| !h.departing && h.key.start_with?("user:", "team:", recruits ? "recruit:" : "user:") }
  end

  # Per holder: real (BO) and projected accounts / ARR, against their ceiling. Accounts terminated or left to reassign
  # in the projection are counted on neither side - not even in their BO holder's portfolio.
  def rows
    real = @entries.reject { |e| e.key.in?([ TERMINATED, RESERVE ]) }.group_by(&:bo_key)
    projected = @entries.group_by(&:key)
    @holders.map do |h|
      real_accounts = real.fetch(h.key, [])
      projected_accounts = projected.fetch(h.key, [])
      comptes = projected_accounts.size
      arr = arr_of(projected_accounts)
      # Upsell potential: the risk each projected account doesn't hold yet, valued on its headcount (BiAccount).
      { holder: h, real_comptes: real_accounts.size, real_arr: arr_of(real_accounts),
        real_arrs: real_accounts.map { |e| e.account.arr.to_f },
        comptes: comptes, arr: arr, basket: comptes > 0 ? arr / comptes : nil,
        upsell: projected_accounts.sum { |e| e.account.upsell_amount }, limit: h.projected_limit,
        remaining: h.projected_limit && h.projected_limit - comptes, over: !h.projected_limit.nil? && comptes > h.projected_limit,
        # BO baseline: a recruit has no capacity yet, a leaving AM still has theirs.
        real_remaining: h.limit && (h.recruit? ? 0 : h.limit) - real_accounts.size,
        # The projected accounts themselves, biggest first, for the holder's drop-down list.
        entries: projected_accounts.sort_by { |e| [ -e.account.arr.to_f, e.account.name.to_s ] } }
    end
  end

  def place_total(key)
    group = @entries.select { |e| e.key == key }
    { count: group.size, arr: arr_of(group) }
  end

  # Applies one bulk action to the accounts behind `keys` ("kind:bi_id"). action: "assign" (to `target`, a
  # holder key), "reserve", "drop", "terminate" or "revert" (back to what the BO says). Returns { done:, skipped: } counts.
  def self.apply!(keys, action:, target: nil, by: nil, suivi: PortfolioSuivi.new("am"))
    new(suivi: suivi).apply!(keys, action: action, target: target, by: by)
  end

  def apply!(keys, action:, target: nil, by: nil)
    by_key = @entries.index_by(&:account_key)
    # An active account this projection doesn't track yet (no holder in the BO, too small for "Comptes sans AM") can
    # still be given to someone - e.g. its CSM, chosen from the AM side's "Répartition projetée".
    selected = Array(keys).uniq.filter_map { |k| by_key[k] || untracked_entry(k) }
    raise Error, "Aucun compte sélectionné." if selected.empty?

    recipient = nil
    if action == "assign"
      recipient = holder(target)
      raise Error, "Destinataire introuvable." unless recipient && assignable_holders.include?(recipient)
    elsif [ "reserve", "drop", TERMINATED, "revert" ].exclude?(action)
      raise Error, "Action inconnue."
    end

    done = skipped = 0
    Projection::Move.transaction do
      selected.each do |entry|
        # Taking an account out of "Résilié" (revert, or giving it to someone) undoes the termination on both sides.
        if entry.key == TERMINATED && action != TERMINATED
          Projection::Move.where(action: TERMINATED, kind: entry.account.kind, bi_id: entry.account.bi_id).delete_all
        end
        if apply_one(entry, action, recipient, by)
          done += 1
        else
          skipped += 1
        end
      end
    end
    { done: done, skipped: skipped }
  end

  private

  def untracked_entry(account_key)
    account = @active_accounts.find { |a| key_of(a) == account_key }
    account && build_entry(account, nil)
  end

  def holder_email(account)
    @suivi.email_of(account)
  end

  def arr_of(entries)
    entries.sum { |e| e.account.arr.to_f }
  end

  def present_user?(key)
    id = key.delete_prefix("user:").to_i
    @users_ids ||= @users.map(&:id).to_set
    @users_ids.include?(id) && !@departing_ids.include?(id)
  end

  def bo_key_for(account)
    email = holder_email(account)
    return NONE if email.blank?

    user = @users_by_email[email]
    user ? "user:#{user.id}" : "hors:#{email}"
  end

  def build_entry(account, move)
    bo_key = bo_key_for(account)
    # Terminated on the other side: terminated here too, whatever this side planned for it.
    if @terminated_keys.include?(key_of(account)) && move&.action != TERMINATED
      return Entry.new(account: account, bo_key: bo_key, key: TERMINATED, move: nil, status: nil)
    end

    key = if move
      case move.action
      when "assign" then holder_key_of(move)
      when "reserve" then RESERVE
      when TERMINATED then TERMINATED
      else DROP
      end
    else
      bo_key
    end
    # An account whose holder is leaving (or no longer an active user) waits in the reserve.
    key = RESERVE if key.start_with?("user:") && !present_user?(key)
    Entry.new(account: account, bo_key: bo_key, key: key, move: move, status: move && status_of(move, account))
  end

  # Whether the BO has caught up with a move since it was made: :applied (it now names the same AM), :conflict
  # (it changed to someone else), or :pending (still as it was - the change remains to be made in the BO).
  def status_of(move, account)
    if move.action == "assign" && move.user && holder_email(account) == move.user.email.downcase
      :applied
    elsif holder_email(account) != move.original_am_email
      :conflict
    else
      :pending
    end
  end

  # AMs, KAMs and team leads (even empty), anyone with a real or projected account, the recruits, the teams, and
  # the BO AMs unknown to the app.
  def build_holders
    used = @entries.flat_map { |e| [ e.bo_key, e.key ] }.to_set
    people = @users.filter_map do |u|
      key = "user:#{u.id}"
      next unless u.role.in?(@suivi.portfolio_roles) || used.include?(key)

      Holder.new(key: key, name: u.name, role: u.role_label, limit: @suivi.account_limit(u.role), user: u, departing: @departing_ids.include?(u.id))
    end
    recruits = @recruits.map do |r|
      Holder.new(key: "recruit:#{r.id}", name: r.name, role: r.role, limit: r.account_limit, recruit: r, departing: false)
    end
    hors = used.select { |k| k.start_with?("hors:") }.sort.map do |key|
      name = @entries.find { |e| e.bo_key == key }&.account&.then { |a| @suivi.name_of(a) } || key.delete_prefix("hors:")
      Holder.new(key: key, name: name, role: "Hors outil", limit: @suivi.hors_outil_limit, departing: false)
    end
    teams = @teams.map do |t|
      Holder.new(key: "team:#{t.id}", name: t.name, role: "Équipe", limit: nil, team: t, departing: false)
    end
    people + recruits + teams + hors
  end

  def holder_key_of(move)
    if move.user_id then "user:#{move.user_id}"
    elsif move.team_id then "team:#{move.team_id}"
    else "recruit:#{move.recruit_id}"
    end
  end

  # Stores (or clears) the move that puts `entry` where the action says. A move matching the BO is no move: it is
  # deleted rather than kept, so "modifiés" only ever lists real differences. Returns false when the action can't
  # apply to this account (a recruit given an account with no AM in the BO, removing an unassigned one...).
  def apply_one(entry, action, recipient, by)
    account = entry.account
    bo_default = entry.bo_key.start_with?("user:") && !present_user?(entry.bo_key) ? RESERVE : entry.bo_key
    wanted = case action
    when "assign"
      return false if recipient.recruit? && entry.bo_key == NONE

      recipient.key
    when "reserve"
      return false if entry.bo_key == NONE

      RESERVE
    when "drop" then DROP
    when TERMINATED then TERMINATED
    else bo_default
    end

    existing = Projection::Move.find_by(suivi: @suivi.key, kind: account.kind, bi_id: account.bi_id)
    if wanted == bo_default
      existing&.destroy!
      return true
    end

    move = existing || Projection::Move.new(suivi: @suivi.key, kind: account.kind, bi_id: account.bi_id)
    move.assign_attributes(
      action: wanted.start_with?("user:", "recruit:", "team:") ? "assign" : wanted,
      user_id: wanted.start_with?("user:") ? wanted.delete_prefix("user:").to_i : nil,
      recruit_id: wanted.start_with?("recruit:") ? wanted.delete_prefix("recruit:").to_i : nil,
      team_id: wanted.start_with?("team:") ? wanted.delete_prefix("team:").to_i : nil,
      original_am_email: holder_email(account), created_by: by
    )
    move.save!
    true
  end
end
