# "Onboarding en cours": the ARR an admin types on an Inbound card when creating it - HubSpot carries none for it.
class AddArrToHubspotDealAssignments < ActiveRecord::Migration[8.1]
  def change
    add_column :hubspot_deal_assignments, :arr, :decimal, precision: 12, scale: 2
  end
end
