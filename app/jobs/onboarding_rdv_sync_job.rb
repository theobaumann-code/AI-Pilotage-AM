# Reads the sales' Google Agendas to date the "Onboarding en cours" cards (OnboardingRdvSync) - scheduled in
# config/recurring.yml. Does nothing until the Google Agenda access is configured.
class OnboardingRdvSyncJob < ApplicationJob
  queue_as :default
  limits_concurrency to: 1, key: "onboarding_rdv_sync", duration: 15.minutes

  def perform
    return Rails.logger.info("[OnboardingRdvSync] Google Agenda non configuré") unless GoogleCalendarClient.configured?

    result = OnboardingRdvSync.sync!
    Rails.logger.info("[OnboardingRdvSync] #{result.filled} date(s) rdv renseignée(s)" +
                      (result.skipped_sales.any? ? ", agendas non lus : #{result.skipped_sales.join(", ")}" : ""))
  end
end
