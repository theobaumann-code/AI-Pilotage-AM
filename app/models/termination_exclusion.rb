# Temporary "Suivi des résiliations" rubric (see ResiliationsEnAttenteController), to be removed with
# BiPendingTermination: a produit set aside by hand, with who did it and why - either excluded from the follow-up, or
# forced as signed and sent to the insurer (its letter went through outside what the BO shows). It holds on the
# produit, so a BI sync or a live BO read keeps it.
class TerminationExclusion < ApplicationRecord
  EXCLUDED = "excluded".freeze
  FORCED_SIGNED = "signed".freeze
  KINDS = [ EXCLUDED, FORCED_SIGNED ].freeze

  belongs_to :deal
  belongs_to :user, optional: true

  normalizes :reason, with: ->(reason) { reason.strip.presence }
  validates :deal_id, uniqueness: true
  validates :reason, length: { maximum: 255 }
  validates :kind, inclusion: { in: KINDS }

  def forced_signed?
    kind == FORCED_SIGNED
  end
end
