# "Onboarding en cours": cards created by hand for the Inbound team's accounts, which HubSpot doesn't carry (no deal
# id), and the share of the GO clients expected to sign, which weighs them in the TAKT.
class AddInboundAndConversionToOnboarding < ActiveRecord::Migration[8.1]
  def change
    add_column :hubspot_deal_assignments, :source, :string, null: false, default: "hubspot"
    change_column_null :hubspot_deal_assignments, :hubspot_deal_id, true
    add_column :app_settings, :onboarding_go_conversion_rate, :integer, null: false, default: 95
  end
end
