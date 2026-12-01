# "Onboarding en cours": the date the onboarding appointment with the client is set for, on each card.
class AddDateRdvToHubspotDealAssignments < ActiveRecord::Migration[8.1]
  def change
    add_column :hubspot_deal_assignments, :date_rdv, :date
  end
end
