# "Suivi de l'onboarding > Pipeline Sales PRO": the last decision taken by hand on a HubSpot deal, with who took it
# (excluded_by). Either set aside (reinstated false): the deal still shows on the board (filter "Exclusion"), but no
# longer counts in the TAKT of "Onboarding en cours" (OnboardingTakt) nor among the signed deals to assign. Or
# reinstated: the deal is kept, even when its estimated ARR is under its threshold (SalesProBoard::Deal#auto_excluded?).
class HubspotDealExclusion < ApplicationRecord
  belongs_to :excluded_by, class_name: "User", optional: true

  validates :hubspot_deal_id, presence: true, uniqueness: true, format: { with: /\A\d+\z/ }

  scope :set_aside, -> { where(reinstated: false) }
end
