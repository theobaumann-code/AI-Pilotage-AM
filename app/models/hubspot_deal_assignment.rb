# The AM a deal of HubSpot's "Sales PRO" pipeline is handed to (see SalesProBoard), and who handed it over.
class HubspotDealAssignment < ApplicationRecord
  belongs_to :user
  belongs_to :assigned_by, class_name: "User", optional: true

  validates :hubspot_deal_id, presence: true, uniqueness: true
end
