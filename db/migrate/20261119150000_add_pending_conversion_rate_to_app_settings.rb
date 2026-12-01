# "Onboarding en cours", TAKT: the HubSpot deals awaiting the client's decision count too, for the share expected to sign.
class AddPendingConversionRateToAppSettings < ActiveRecord::Migration[8.1]
  def change
    add_column :app_settings, :onboarding_pending_conversion_rate, :integer, null: false, default: 50
  end
end
