# "Onboarding en cours", TAKT: the conversion rate of the deals awaiting the client's decision is 48,6 %, so it takes a
# decimal (one digit) rather than a whole percentage.
class PendingConversionRateToDecimal < ActiveRecord::Migration[8.1]
  def up
    change_column :app_settings, :onboarding_pending_conversion_rate, :decimal, precision: 4, scale: 1, null: false, default: 48.6
    execute "UPDATE app_settings SET onboarding_pending_conversion_rate = 48.6"
  end

  def down
    change_column :app_settings, :onboarding_pending_conversion_rate, :integer, null: false, default: 50
  end
end
