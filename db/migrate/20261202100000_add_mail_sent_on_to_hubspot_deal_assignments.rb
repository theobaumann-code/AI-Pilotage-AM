# "Onboarding en cours": the day the onboarding mails were sent to the client, set on the card ("Envoi des mails"), and
# counted day by day in the "TAKT par étape" tab.
class AddMailSentOnToHubspotDealAssignments < ActiveRecord::Migration[8.1]
  def change
    add_column :hubspot_deal_assignments, :mail_sent_on, :date
  end
end
