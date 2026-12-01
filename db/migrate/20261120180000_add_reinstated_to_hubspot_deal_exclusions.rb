# "Suivi de l'onboarding > Pipeline Sales PRO": a deal reinstated by hand is kept in the follow-up even when its
# estimated ARR is under its threshold - the manual decision overrides the automatic exclusion.
class AddReinstatedToHubspotDealExclusions < ActiveRecord::Migration[8.1]
  def change
    add_column :hubspot_deal_exclusions, :reinstated, :boolean, default: false, null: false
  end
end
