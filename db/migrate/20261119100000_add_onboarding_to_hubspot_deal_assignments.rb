# "Onboarding en cours": a HubSpot deal handed to an AM is then onboarded step by step. The sales and the HubSpot link
# are copied at assignment, so the card shows them without reading HubSpot again.
class AddOnboardingToHubspotDealAssignments < ActiveRecord::Migration[8.1]
  def change
    change_table :hubspot_deal_assignments, bulk: true do |t|
      t.string :sales_name
      t.string :deal_url
      t.string :onboarding_step, null: false, default: "Onboarding à faire"
      t.references :onboarding_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.datetime :onboarding_at
    end
  end
end
