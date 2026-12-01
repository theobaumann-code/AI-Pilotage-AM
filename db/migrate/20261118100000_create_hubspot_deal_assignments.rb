# "Suivi de l'onboarding > Pipeline Sales PRO": the AM a HubSpot deal is handed to once signed. Kept here, HubSpot is
# only read. The deal's name is copied at assignment so the row still says which deal it was if HubSpot drops it.
class CreateHubspotDealAssignments < ActiveRecord::Migration[8.1]
  def change
    create_table :hubspot_deal_assignments do |t|
      t.string :hubspot_deal_id, null: false
      t.string :deal_name
      t.references :user, null: false, foreign_key: true
      t.references :assigned_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.timestamps
    end
    add_index :hubspot_deal_assignments, :hubspot_deal_id, unique: true
  end
end
