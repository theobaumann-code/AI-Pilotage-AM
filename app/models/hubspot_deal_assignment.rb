# The AM a deal of HubSpot's "Sales PRO" pipeline is handed to (see SalesProBoard), and who handed it over; then its
# onboarding by that AM ("Onboarding en cours"), step by step, with who moved it last.
class HubspotDealAssignment < ApplicationRecord
  ONBOARDING_STEPS = [ "Onboarding à faire", "Onboarding en cours", "Onboarding fait" ].freeze

  belongs_to :user
  belongs_to :assigned_by, class_name: "User", optional: true
  belongs_to :onboarding_by, class_name: "User", optional: true

  validates :hubspot_deal_id, presence: true, uniqueness: true
  validates :onboarding_step, inclusion: { in: ONBOARDING_STEPS }
end
