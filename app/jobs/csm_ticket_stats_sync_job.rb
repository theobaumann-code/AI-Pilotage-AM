# Refreshes csm_ticket_stats from BigQuery for "Dashboard CSM" - scheduled in config/recurring.yml, and run by the
# administrators' "Synchroniser maintenant" on the page.
class CsmTicketStatsSyncJob < ApplicationJob
  queue_as :default
  limits_concurrency to: 1, key: "csm_ticket_stats_sync", duration: 15.minutes

  def perform
    count = CsmTicketStatsSync.sync!
    Rails.logger.info("[CsmTicketStatsSync] #{count} lignes synchronisées")
  rescue BigQueryClient::QueryError => error
    Rails.logger.error("[CsmTicketStatsSync] #{error.message}")
  end
end
