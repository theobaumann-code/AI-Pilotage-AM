# "Onboarding en cours": the checks an AM ticks on a deal's card before it can be "Onboarding fait".
class AddOnboardingChecksToHubspotDealAssignments < ActiveRecord::Migration[8.1]
  def change
    change_table :hubspot_deal_assignments, bulk: true do |t|
      t.boolean :check_zendesk, null: false, default: false
      t.boolean :check_bo, null: false, default: false
      t.boolean :check_setup, null: false, default: false
      t.boolean :check_emails, null: false, default: false
    end
  end
end
