# "Onboarding en cours > TAKT par étape": the business days each step normally comes after the one before - the
# appointment after the deal's attribution, the mails after the appointment. The expected count of a step is that of
# the attribution, shifted by these lags (OnboardingTaktStages).
class AddOnboardingStageLagsToAppSettings < ActiveRecord::Migration[8.1]
  def change
    add_column :app_settings, :onboarding_rdv_lag_days, :integer, default: 0, null: false
    add_column :app_settings, :onboarding_mail_lag_days, :integer, default: 0, null: false
  end
end
