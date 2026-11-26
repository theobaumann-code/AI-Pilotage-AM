# "Coordination du paramétrage": every onboarding already handed to an AM ("Onboarding en cours"), with its AM, its
# CSM, its step, the date it was handed (the card's creation), its appointment ("Date rdv") and where the subscription
# of each of its products stands in the BO (BoSubscriptions). By default, soonest appointment first, then the cards
# without one, oldest handed first; every column sorts. An AM sees their own; admins and lecteurs every one.
class CoordinationParametrageController < ApplicationController
  SORTS = {
    compte: ->(a, _) { a.deal_name.to_s.downcase },
    am: ->(a, _) { a.user.name.downcase },
    csm: ->(a, _) { a.csm&.name&.downcase },
    etape: ->(a, _) { HubspotDealAssignment::ONBOARDING_STEPS.index(a.onboarding_step) },
    attribution: ->(a, _) { a.created_at.to_f },
    rdv: ->(a, _) { a.date_rdv&.jd },
    souscription: ->(a, subs) { subs && a.hubspot_deal_id && subs[a.hubspot_deal_id]&.rank }
  }.freeze

  def show
    scope = HubspotDealAssignment.includes(:user, :csm)
    scope = scope.where(user: current_user) unless current_user.privileged? || current_user.read_only?
    assignments = scope.to_a
    load_subscriptions(assignments)
    @pager = TablePager.new(assignments, params: params.reverse_merge("co_size" => 100), prefix: "co",
                            sort_procs: sort_procs, default_sort: :defaut)
  end

  private

  # A missing value (no CSM, no appointment, no subscription read) stays last whichever the direction. Ties keep the
  # oldest handed first, so the order never depends on the machine.
  def sort_procs
    desc = params[:co_dir] == "desc"
    procs = SORTS.transform_values do |value|
      lambda do |a|
        tie = desc ? -a.created_at.to_f : a.created_at.to_f
        (v = value.call(a, @subscriptions)).nil? ? [ desc ? 0 : 1, 0, tie ] : [ desc ? 1 : 0, v, tie ]
      end
    end
    procs.merge(defaut: ->(a) { a.date_rdv ? [ 0, a.date_rdv.jd, a.created_at.to_f ] : [ 1, 0, a.created_at.to_f ] })
  end

  # { HubSpot deal id => BoSubscriptions::Card }; nil, with @subscriptions_error, when the BI can't be read.
  def load_subscriptions(assignments)
    @subscriptions = BoSubscriptions.new.read(assignments.filter_map(&:hubspot_deal_id))
  rescue BigQueryClient::QueryError => error
    @subscriptions = nil
    @subscriptions_error = "Statuts de souscription indisponibles : #{error.message}"
  end
end
