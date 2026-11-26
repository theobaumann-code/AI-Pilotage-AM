# "Coordination du paramétrage": every onboarding already handed to an AM ("Onboarding en cours"), with its AM, its
# CSM, the date it was handed (the card's creation) and its appointment ("Date rdv"). Soonest appointment first; the
# cards without one after, oldest handed first. An AM sees their own; admins and lecteurs every one.
class CoordinationParametrageController < ApplicationController
  def show
    scope = HubspotDealAssignment.includes(:user, :csm)
    scope = scope.where(user: current_user) unless current_user.privileged? || current_user.read_only?
    @assignments = scope.to_a.sort_by do |a|
      a.date_rdv ? [ 0, a.date_rdv.jd, a.created_at.to_f ] : [ 1, 0, a.created_at.to_f ]
    end
  end
end
