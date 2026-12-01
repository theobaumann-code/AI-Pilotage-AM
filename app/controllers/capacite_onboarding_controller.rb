# "Attribution des onboarding > Capacité": the cards each AM has to start or in progress, and how many accounts each
# AM / KAM / team lead, then each CSM, can still take (OnboardingCapacity), to pick whom to hand the next deal to. An
# AM sees their own rows; admins and lecteurs every person's. Admins change the ARR tiers and objectives here, through
# the routes of "Onboarding en cours".
class CapaciteOnboardingController < ApplicationController
  include OnboardingCapacity

  def show
    @every_am = current_user.privileged? || current_user.read_only?
    scope = HubspotDealAssignment.includes(:user)
    scope = scope.where(user: current_user) unless @every_am
    load_per_am(scope.to_a)
    load_capacity
  end
end
