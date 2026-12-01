# "Suivi de l'onboarding > Pipeline Sales PRO" (SalesProBoard): HubSpot's Sales PRO deals by stage, to follow the Go
# clients and the signatures, and hand each signed deal to an AM. Everyone reads it; only administrators assign,
# exclude, reinstate or re-read HubSpot.
class PipelineSalesProController < ApplicationController
  before_action :require_admin!, except: :show

  def show
    @period = params[:periode].present? ? params[:periode].to_i : SalesProBoard::DEFAULT_PERIOD
    @q = params[:q].to_s.strip
    @owners = Array(params[:sales]).map(&:to_s).compact_blank
    # By default, the deals with no AM yet and not excluded: those still to deal with.
    @ams = params.key?(:am) ? Array(params[:am]).map(&:to_s).compact_blank : [ SalesProBoard::NO_AM ]
    @exclusion = SalesProBoard::EXCLUSIONS.key?(params[:exclusion].to_s) ? params[:exclusion].to_s : SalesProBoard::DEFAULT_EXCLUSION
    unless HubspotClient.configured?
      @error = "Connexion à HubSpot non configurée : renseignez HUBSPOT_PRIVATE_APP_TOKEN."
      return
    end

    @board = SalesProBoard.load(period: @period)
    @period = @board.period
    # The stages picked; none picked yet: all of them.
    @stage_labels = params.key?(:etapes) ? Array(params[:etapes]).map(&:to_s).compact_blank : @board.stages.map(&:label)
    @stages = @board.stages.select { |s| @stage_labels.include?(s.label) }
    @deals = @board.filter(q: @q, owners: @owners, ams: @ams, exclusion: @exclusion)
    @columns = @board.columns(@deals)
    @to_assign = @board.unassigned_won(@deals)
    @assignable = User.onboardable.order(:name)
  rescue HubspotClient::Error => error
    @error = error.message
  end

  # Reads HubSpot again instead of the few minutes' cache.
  def refresh
    SalesProBoard.load(period: params[:periode].to_i, force: true) if HubspotClient.configured?
    redirect_to pipeline_sales_pro_path(request.query_parameters.except("authenticity_token")), notice: "HubSpot relu."
  rescue HubspotClient::Error => error
    redirect_to pipeline_sales_pro_path(request.query_parameters.except("authenticity_token")), alert: error.message
  end

  # Hands a deal to an AM, or takes it back (no user_id). The page keeps its place: JSON from the card, or a redirect.
  def assign
    deal_id = params[:deal_id].to_s
    return respond_assign(false, "Deal introuvable.") unless deal_id.match?(/\A\d+\z/)

    if params[:user_id].blank?
      HubspotDealAssignment.where(hubspot_deal_id: deal_id).destroy_all
      return respond_assign(true, "#{params[:deal_name].presence || "Le deal"} n'est plus attribué.")
    end

    user = User.onboardable.find_by(id: params[:user_id])
    return respond_assign(false, "AM introuvable.") unless user

    assignment = HubspotDealAssignment.find_or_initialize_by(hubspot_deal_id: deal_id)
    # The deal's name, sales and HubSpot link are copied for "Onboarding en cours", which doesn't read HubSpot.
    assignment.assign_attributes(user: user, assigned_by: current_user,
                                 deal_name: params[:deal_name].to_s.presence || assignment.deal_name,
                                 sales_name: params[:sales_name].to_s.presence || assignment.sales_name,
                                 deal_url: safe_hubspot_url(params[:deal_url]) || assignment.deal_url)
    if assignment.save
      respond_assign(true, "#{assignment.deal_name || "Le deal"} attribué à #{user.name}.")
    else
      respond_assign(false, assignment.errors.full_messages.to_sentence)
    end
  end

  # Sets a deal aside: it no longer counts in the TAKT of "Onboarding en cours". HubSpot is not modified. Refused once
  # the deal is handed to an AM: its onboarding has started, take it back from the AM first.
  def exclude
    deal_id = params[:deal_id].to_s
    return redirect_back_or_to(pipeline_sales_pro_path, alert: "Deal introuvable.") unless deal_id.match?(/\A\d+\z/)
    if (assignment = HubspotDealAssignment.includes(:user).find_by(hubspot_deal_id: deal_id))
      return redirect_back_or_to(pipeline_sales_pro_path,
                                 alert: "#{params[:deal_name].presence || "Le deal"} est attribué à #{assignment.user.name} : retirez-lui avant de l'exclure.")
    end

    exclusion = decide(deal_id, reinstated: false)
    redirect_back_or_to pipeline_sales_pro_path, notice: "#{exclusion.deal_name || "Le deal"} exclu du suivi de l'onboarding et du TAKT."
  end

  # Brings a deal back, whether it was excluded by hand or by its estimated ARR: kept from now on, even should its
  # estimate fall under the threshold, until it is excluded by hand again.
  def reinstate
    deal_id = params[:deal_id].to_s
    return redirect_back_or_to(pipeline_sales_pro_path, alert: "Deal introuvable.") unless deal_id.match?(/\A\d+\z/)

    exclusion = decide(deal_id, reinstated: true)
    redirect_back_or_to pipeline_sales_pro_path, notice: "#{exclusion.deal_name || "Le deal"} réintégré au suivi de l'onboarding."
  end

  private

  # The deal's last decision by hand (HubspotDealExclusion), and who took it.
  def decide(deal_id, reinstated:)
    exclusion = HubspotDealExclusion.find_or_initialize_by(hubspot_deal_id: deal_id)
    exclusion.update!(deal_name: params[:deal_name].to_s.presence || exclusion.deal_name, excluded_by: current_user, reinstated: reinstated)
    exclusion
  end

  # Only a link to HubSpot is kept: the card renders it as is.
  def safe_hubspot_url(url)
    url = url.to_s
    url if url.start_with?("https://app.hubspot.com/")
  end

  def respond_assign(ok, message)
    respond_to do |format|
      format.json { ok ? head(:no_content) : render(json: { error: message }, status: :unprocessable_entity) }
      format.any { redirect_back_or_to pipeline_sales_pro_path, (ok ? :notice : :alert) => message }
    end
  end
end
