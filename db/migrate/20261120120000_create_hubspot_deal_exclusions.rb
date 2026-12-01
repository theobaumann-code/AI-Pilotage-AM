# "Suivi de l'onboarding > Pipeline Sales PRO": a HubSpot deal set aside by hand, left out of the TAKT of
# "Onboarding en cours". Held on the HubSpot deal id, so a deal can be excluded before it is handed to an AM.
class CreateHubspotDealExclusions < ActiveRecord::Migration[8.1]
  def change
    create_table :hubspot_deal_exclusions do |t|
      t.string :hubspot_deal_id, null: false, index: { unique: true }
      t.string :deal_name
      t.references :excluded_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.timestamps
    end
  end
end
