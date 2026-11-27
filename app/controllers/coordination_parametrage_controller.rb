# "Coordination du paramétrage": every onboarding already handed to an AM ("Onboarding en cours"), with its AM, its
# CSM, its step, the date it was handed (the card's creation) and its appointment ("Date rdv"), in two tables read
# from the BO (BoSubscriptions): where the subscription of each product stands, then its set-up (Ops status). By
# default, soonest appointment first, then the cards without one, oldest handed first; every column sorts, and each
# table filters on its status. An AM sees their own; admins and lecteurs every one.
class CoordinationParametrageController < ApplicationController
  SORTS = {
    compte: ->(a, _) { a.deal_name.to_s.downcase },
    am: ->(a, _) { a.user.name.downcase },
    csm: ->(a, _) { a.csm&.name&.downcase },
    etape: ->(a, _) { HubspotDealAssignment::ONBOARDING_STEPS.index(a.onboarding_step) },
    attribution: ->(a, _) { a.created_at.to_f },
    rdv: ->(a, _) { a.date_rdv&.jd }
  }.freeze
  # Each table: its query prefix, its filter param, the statuses it filters on, and how a card reads its status / rank.
  TABLES = {
    souscription: { prefix: "co", filter: "souscriptions", statuses: BoSubscriptions::STATUSES, status: :status, rank: :rank,
                    default: [ BoSubscriptions::WAITING, BoSubscriptions::NOT_STARTED ] },
    parametrage: { prefix: "pa", filter: "parametrages", statuses: BoSubscriptions::SETTING_STATUSES, status: :setting_status,
                   rank: :setting_rank, default: [ BoSubscriptions::PARTLY_SET_UP, BoSubscriptions::SET_UP ] }
  }.freeze

  def show
    scope = HubspotDealAssignment.includes(:user, :csm)
    scope = scope.where(user: current_user) unless current_user.privileged? || current_user.read_only?
    assignments = scope.to_a
    load_subscriptions(assignments)
    # Pre-filtered on what's still to do (TABLES' default). The form always sends its filter (see _table), so
    # unchecking every box shows every card rather than falling back to the default.
    @filters = TABLES.to_h do |key, t|
      [ key, params.key?(t[:filter]) ? Array(params[t[:filter]]).map(&:to_s) & t[:statuses] : t[:default] ]
    end
    @pagers = TABLES.to_h do |key, t|
      rows = @subscriptions && @filters[key].any? ? assignments.select { |a| @filters[key].include?(card(a)&.public_send(t[:status])) } : assignments
      [ key, TablePager.new(rows, params: params.reverse_merge("#{t[:prefix]}_size" => 100), prefix: t[:prefix],
                            sort_procs: sort_procs(key), default_sort: :defaut) ]
    end
  end

  private

  # A card's BoSubscriptions::Card: nil when the BI couldn't be read, or for an Inbound card (no HubSpot deal).
  def card(assignment)
    @subscriptions && assignment.hubspot_deal_id && @subscriptions[assignment.hubspot_deal_id]
  end

  # A missing value (no CSM, no appointment, no status read) stays last whichever the direction. Ties keep the
  # oldest handed first, so the order never depends on the machine.
  def sort_procs(table)
    desc = params["#{TABLES[table][:prefix]}_dir"] == "desc"
    rank = TABLES[table][:rank]
    sorts = SORTS.merge(table => ->(a, _) { card(a)&.public_send(rank) })
    procs = sorts.transform_values do |value|
      lambda do |a|
        tie = desc ? -a.created_at.to_f : a.created_at.to_f
        (v = value.call(a, nil)).nil? ? [ desc ? 0 : 1, 0, tie ] : [ desc ? 1 : 0, v, tie ]
      end
    end
    procs.merge(defaut: ->(a) { a.date_rdv ? [ 0, a.date_rdv.jd, a.created_at.to_f ] : [ 1, 0, a.created_at.to_f ] })
  end

  # { HubSpot deal id => BoSubscriptions::Card }; nil, with @subscriptions_error, when the BI can't be read.
  def load_subscriptions(assignments)
    @subscriptions = BoSubscriptions.new.read(assignments.filter_map(&:hubspot_deal_id))
  rescue BigQueryClient::QueryError => error
    @subscriptions = nil
    @subscriptions_error = "Statuts de souscription et de paramétrage indisponibles : #{error.message}"
  end
end
