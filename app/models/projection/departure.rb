# An app user who won't carry a portfolio next campaign: their BO accounts go back to the pool to reassign. Per
# suivi (PortfolioSuivi): leaving the CSM projection says nothing of the AM one.
class Projection::Departure < ApplicationRecord
  belongs_to :user

  scope :for_suivi, ->(suivi) { where(suivi: suivi.to_s) }

  validates :suivi, inclusion: { in: PortfolioSuivi::KEYS }
  validates :user_id, uniqueness: { scope: :suivi }
end
