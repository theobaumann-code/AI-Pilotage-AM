# "Onboarding en cours", TAKT: the time an onboarding may take (business days from the assignment), the date every
# remaining onboarding must be done by, and from when the signed HubSpot deals count among the remaining ones.
class AddOnboardingTaktSettingsToAppSettings < ActiveRecord::Migration[8.1]
  def change
    change_table :app_settings, bulk: true do |t|
      t.integer :onboarding_delay_days, null: false, default: 10
      t.date :onboarding_deadline, null: false, default: "2026-12-31"
      t.date :onboarding_signed_since, null: false, default: "2026-11-01"
    end
  end
end
