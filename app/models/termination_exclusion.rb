# Temporary "Suivi des résiliations" rubric (see ResiliationsEnAttenteController), to be removed with
# BiPendingTermination: a produit set aside by hand, with who did it and why. It holds on the produit, so a BI sync
# or a live BO read keeps it.
class TerminationExclusion < ApplicationRecord
  belongs_to :deal
  belongs_to :user, optional: true

  normalizes :reason, with: ->(reason) { reason.strip.presence }
  validates :deal_id, uniqueness: true
  validates :reason, length: { maximum: 255 }
end
