# "Dashboard CSM" and its sub-pages: the first six pages of the Looker Studio report "BI - CSM" (Zendesk tickets of
# the CSM teams) inside Pilotage AM - see CsmDashboard for the figures. Open to every user, like the report; the
# period, Équipe and Agent filters stay in the URL and follow from one sub-page to the next ("Recap client" adds its
# Client filter). Only the administrators run the BigQuery sync by hand (CsmTicketStatsSync, otherwise scheduled in
# config/recurring.yml).
class DashboardCsmController < ApplicationController
  # [action, label] in the report's order: the sub-navigation of every page.
  PAGES = [
    [ :show, "Vue d'ensemble" ],
    [ :pilotage, "Pilotage" ],
    [ :productivite, "Productivité" ],
    [ :qualite, "Qualité" ],
    [ :experience, "Expérience client" ],
    [ :clients, "Recap client" ]
  ].freeze

  before_action :require_admin!, only: :sync
  before_action :load_dashboard, except: :sync

  def show; end
  def pilotage; end
  def productivite; end
  def qualite; end
  def experience; end

  def clients
    @client_options = CsmDashboard.client_options
  end

  def sync
    count = CsmTicketStatsSync.sync!
    redirect_back_or_to dashboard_csm_path, notice: "Tickets Zendesk synchronisés : #{count} lignes."
  rescue BigQueryClient::QueryError => error
    redirect_back_or_to dashboard_csm_path, alert: "Synchronisation BI impossible : #{error.message}"
  end

  private

  def load_dashboard
    today = Time.find_zone("Europe/Paris").today
    @start_date = date_param(:du) || today.beginning_of_year
    @end_date = date_param(:au) || today
    @start_date, @end_date = @end_date, @start_date if @start_date > @end_date
    @equipe_options = CsmTicketEvent::EQUIPES
    @equipes = Array(params[:equipes]).reject(&:blank?) & @equipe_options
    @agent_options = CsmDashboard.agent_options(@equipes, @start_date..@end_date)
    @agents = Array(params[:agents]).reject(&:blank?) & @agent_options
    @clients = action_name == "clients" ? Array(params[:clients]).reject(&:blank?) : []
    @dashboard = CsmDashboard.new(start_date: @start_date, end_date: @end_date, equipes: @equipes, agents: @agents,
      clients: @clients)
    @last_synced_at = CsmTicketEvent.last_synced_at
  end

  def date_param(key)
    Date.iso8601(params[key].to_s)
  rescue Date::Error
    nil
  end
end
