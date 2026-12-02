# "Onboarding en cours": a Date rdv read from the sales' Google Agenda (OnboardingRdvSync) rather than typed by hand.
# The sync keeps such a date up to date while the meeting moves; a date set by hand is never touched again.
class AddDateRdvFromCalendarToHubspotDealAssignments < ActiveRecord::Migration[8.1]
  def change
    add_column :hubspot_deal_assignments, :date_rdv_from_calendar, :boolean, default: false, null: false
  end
end
