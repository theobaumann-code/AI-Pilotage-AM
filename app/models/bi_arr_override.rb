# "Attribution portefeuille": a BI account whose ARR is forced to its real invoicing - the last complete invoiced
# period, annualised, of every contract that has one - instead of the Analytics estimate, with who did it and why.
# It holds on the BI account (kind + bi_id), so a sync keeps it (BiPortfolioSync reads it).
class BiArrOverride < ApplicationRecord
  belongs_to :user, optional: true

  normalizes :reason, with: ->(reason) { reason.strip.presence }
  validates :bi_id, uniqueness: { scope: :kind }
  validates :reason, length: { maximum: 255 }

  def self.keys
    pluck(:kind, :bi_id).to_set
  end

  def self.for(account)
    find_by(kind: account.kind, bi_id: account.bi_id)
  end
end
