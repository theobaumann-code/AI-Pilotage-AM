# "Suivi de l'onboarding > Pipeline Sales PRO": a HubSpot deal set aside by hand, with who did it. An excluded deal
# still shows on the board (filter "Exclusion"), but no longer counts in the TAKT of "Onboarding en cours"
# (OnboardingTakt) nor among the signed deals to assign.
class HubspotDealExclusion < ApplicationRecord
  belongs_to :excluded_by, class_name: "User", optional: true

  validates :hubspot_deal_id, presence: true, uniqueness: true, format: { with: /\A\d+\z/ }
end
