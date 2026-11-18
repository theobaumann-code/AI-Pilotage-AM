# "Onboarding en cours": the HubSpot deals handed to an AM in "Suivi de l'onboarding > Pipeline Sales PRO", as a Kanban
# of their onboarding (HubspotDealAssignment::ONBOARDING_STEPS). An AM sees and moves their own deals; an admin every
# AM's, with an AM filter; a lecteur sees every AM's without moving any.
class OnboardingEnCoursController < ApplicationController
  def show
    @every_am = every_am?
    scope = HubspotDealAssignment.includes(:user, :onboarding_by)
    scope = scope.where(user: current_user) unless @every_am
    assignments = scope.to_a
    @am_options = assignments.map { |a| a.user.name }.uniq.sort_by { |n| I18n.transliterate(n).downcase }
    @ams = @every_am ? Array(params[:ams]).map(&:to_s).compact_blank : []
    @q = params[:q].to_s.strip
    words = fold(@q).split
    shown = assignments.select do |a|
      (@ams.empty? || @ams.include?(a.user.name)) &&
        (words.empty? || words.all? { |w| fold("#{a.deal_name} #{a.sales_name} #{a.user.name}").include?(w) })
    end
    @columns = shown.sort_by { |a| fold(a.deal_name) }.group_by(&:onboarding_step)
  end

  # Moves a deal to another onboarding step: JSON from a dropped card (the page stays as it is), a redirect otherwise.
  def step
    assignment = HubspotDealAssignment.find_by(id: params[:assignment_id])
    unless assignment && !current_user.read_only? && (every_am? || assignment.user_id == current_user.id)
      return respond_step(false, "Deal introuvable.")
    end

    if assignment.update(onboarding_step: params[:step].to_s, onboarding_by: current_user, onboarding_at: Time.current)
      respond_step(true, "#{assignment.deal_name || "Le deal"} : #{assignment.onboarding_step}.")
    else
      respond_step(false, assignment.errors.full_messages.to_sentence)
    end
  end

  private

  def every_am?
    current_user.privileged? || current_user.read_only?
  end

  def fold(text)
    I18n.transliterate(text.to_s).downcase
  end

  def respond_step(ok, message)
    respond_to do |format|
      format.json { ok ? head(:no_content) : render(json: { error: message }, status: :unprocessable_entity) }
      format.any { redirect_back_or_to onboarding_en_cours_path, (ok ? :notice : :alert) => message }
    end
  end
end
