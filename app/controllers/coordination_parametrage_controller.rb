# "Coordination du paramétrage", to set the Ops' priorities: every onboarding already handed to an AM ("Onboarding en
# cours", origin Acquisition) and every company renewed as a "Nouveau contrat" ("Démarches de renouvellement", origin
# Renew), with its AM, its CSM, its step, the date it was handed (the card's creation) and its date: the appointment
# for an onboarding ("Date rdv"), the day the mail was sent for a renew. Two tables read from the BO (BoSubscriptions):
# where the subscription of each product stands, then its set-up (Ops status) - an onboarding's only, through its
# HubSpot deal; a renew has none, so it stays listed whatever the status filter. By default, soonest date first, then
# the rows without one, oldest handed first; every column sorts, and each table filters on its status. An AM sees
# their own; admins and lecteurs every one.
class CoordinationParametrageController < ApplicationController
  ACQUISITION = "Acquisition".freeze
  RENEW = "Renew".freeze
  # One row of the tables, an onboarding's or a renew's. since: when it was handed, to break ties (a renew without
  # one: when its card first moved, or its company's creation).
  Row = Struct.new(:origin, :name, :user, :csm, :step, :step_rank, :attributed_on, :date, :hubspot_deal_id, :inbound,
                   :since, keyword_init: true) do
    def renew? = origin == RENEW
  end

  SORTS = {
    compte: ->(r) { r.name.to_s.downcase },
    origine: ->(r) { r.origin },
    am: ->(r) { r.user.name.downcase },
    csm: ->(r) { r.csm&.name&.downcase },
    etape: ->(r) { r.step_rank },
    attribution: ->(r) { r.attributed_on&.jd },
    rdv: ->(r) { r.date&.jd }
  }.freeze
  # Each table: its query prefix, its filter param, the statuses it filters on, and how a card reads its status / rank.
  TABLES = {
    souscription: { prefix: "co", filter: "souscriptions", statuses: BoSubscriptions::STATUSES, status: :status, rank: :rank,
                    default: [ BoSubscriptions::WAITING, BoSubscriptions::NOT_STARTED ] },
    parametrage: { prefix: "pa", filter: "parametrages", statuses: BoSubscriptions::SETTING_STATUSES, status: :setting_status,
                   rank: :setting_rank, default: [ BoSubscriptions::PARTLY_SET_UP, BoSubscriptions::SET_UP ] }
  }.freeze

  def show
    rows = onboarding_rows + renew_rows
    load_subscriptions(rows)
    # Pre-filtered on what's still to do (TABLES' default). The form always sends its filter (see _table), so
    # unchecking every box shows every card rather than falling back to the default.
    @filters = TABLES.to_h do |key, t|
      [ key, params.key?(t[:filter]) ? Array(params[t[:filter]]).map(&:to_s) & t[:statuses] : t[:default] ]
    end
    @pagers = TABLES.to_h do |key, t|
      shown = if @subscriptions && @filters[key].any?
        rows.select { |r| r.renew? || @filters[key].include?(card(r)&.public_send(t[:status])) }
      else
        rows
      end
      [ key, TablePager.new(shown, params: params.reverse_merge("#{t[:prefix]}_size" => 100), prefix: t[:prefix],
                            sort_procs: sort_procs(key), default_sort: :defaut) ]
    end
  end

  private

  # A row's BoSubscriptions::Card: nil when the BI couldn't be read, for an Inbound card or a renew (no HubSpot deal).
  helper_method def card(row)
    @subscriptions && row.hubspot_deal_id && @subscriptions[row.hubspot_deal_id]
  end

  def sees_every_am?
    current_user.privileged? || current_user.read_only?
  end

  def onboarding_rows
    scope = HubspotDealAssignment.includes(:user, :csm)
    scope = scope.where(user: current_user) unless sees_every_am?
    scope.map do |a|
      Row.new(origin: ACQUISITION, name: a.deal_name || "Deal #{a.hubspot_deal_id}", user: a.user, csm: a.csm,
              step: a.onboarding_step, step_rank: HubspotDealAssignment::ONBOARDING_STEPS.index(a.onboarding_step),
              attributed_on: a.created_at.in_time_zone("Europe/Paris").to_date, date: a.date_rdv,
              hubspot_deal_id: a.hubspot_deal_id, inbound: a.inbound?, since: a.created_at)
    end
  end

  # One row per company with a "Nouveau contrat" (a card of Démarches de renouvellement), its step and mail date.
  def renew_rows
    companies = Company.includes(:user).where(id: ProduitDeal.where(statut_renouvellement: "Nouveau contrat").select(:company_id))
    companies = companies.where(user: current_user) unless sees_every_am?
    onboardings = NewContractOnboarding.where(company_id: companies.map(&:id)).index_by(&:company_id)
    offset = HubspotDealAssignment::ONBOARDING_STEPS.size
    companies.map do |company|
      o = onboardings[company.id]
      step = o&.step || NewContractOnboarding::STEPS.first
      Row.new(origin: RENEW, name: company.name, user: company.user, step: step,
              step_rank: offset + NewContractOnboarding::STEPS.index(step), date: o&.mail_sent_on,
              since: o&.created_at || company.created_at)
    end
  end

  # A missing value (no CSM, no date, no status read) stays last whichever the direction. Ties keep the oldest
  # handed first, so the order never depends on the machine.
  def sort_procs(table)
    desc = params["#{TABLES[table][:prefix]}_dir"] == "desc"
    rank = TABLES[table][:rank]
    sorts = SORTS.merge(table => ->(r) { card(r)&.public_send(rank) })
    procs = sorts.transform_values do |value|
      lambda do |r|
        tie = desc ? -r.since.to_f : r.since.to_f
        (v = value.call(r)).nil? ? [ desc ? 0 : 1, 0, tie ] : [ desc ? 1 : 0, v, tie ]
      end
    end
    procs.merge(defaut: ->(r) { r.date ? [ 0, r.date.jd, r.since.to_f ] : [ 1, 0, r.since.to_f ] })
  end

  # { HubSpot deal id => BoSubscriptions::Card }; nil, with @subscriptions_error, when the BI can't be read.
  def load_subscriptions(rows)
    @subscriptions = BoSubscriptions.new.read(rows.filter_map(&:hubspot_deal_id))
  rescue BigQueryClient::QueryError => error
    @subscriptions = nil
    @subscriptions_error = "Statuts de souscription et de paramétrage indisponibles : #{error.message}"
  end
end
