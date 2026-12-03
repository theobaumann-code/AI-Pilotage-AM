class AppSetting < ApplicationRecord
  # "Onboarding en cours", TAKT (OnboardingTakt).
  validates :onboarding_delay_days, numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: 120 }
  validates :onboarding_rdv_lag_days, :onboarding_mail_lag_days, numericality: { only_integer: true, in: 0..60 }
  validates :onboarding_deadline, :onboarding_signed_since, presence: true
  validates :onboarding_go_conversion_rate, numericality: { only_integer: true, in: 0..100 }
  validates :onboarding_pending_conversion_rate, numericality: { in: 0..100 }
  # "Onboarding en cours", the amounts of the ARR tiers changed from their default (ArrTier).
  validate :arr_tiers_are_amounts

  # Singleton row — the "année en cours" the whole app pivots around, matching state.anneeEnCours
  # in the original (a single global value, not per-AM).
  def self.instance
    first_or_create!(annee_en_cours: Date.current.year)
  end

  # No longer a stored column — "churn non accompagné" is tracked entreprise par entreprise (plus an
  # "Autre" catch-all for small accounts) in NonAccompagneChurnEntry instead of one lump figure admins
  # typed in directly. Kept as a method of the same name so PortfolioSummary#non_accompagne_churn and
  # every view that reads @app_setting.churn_non_accompagne don't need to know the source changed.
  def churn_non_accompagne
    NonAccompagneChurnEntry.sum(:amount)
  end

  private

  def arr_tiers_are_amounts
    bad = arr_tiers.to_h.reject { |key, amount| key.in?(ArrTier::KEYS) && amount.is_a?(Integer) && amount >= 0 }
    errors.add(:base, "Les paliers d'ARR doivent être des montants positifs ou nuls.") if bad.any?
  end
end
