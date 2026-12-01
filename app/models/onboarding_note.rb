# One dated comment on a card of "Onboarding en cours" - append-only, like the RiskNote log of "Entreprises à
# risque": what was done or is blocking, so nothing written by someone else is overwritten. Its author is gone (nil)
# once deleted.
class OnboardingNote < ApplicationRecord
  belongs_to :hubspot_deal_assignment
  belongs_to :user, optional: true

  validates :content, presence: true

  default_scope { order(created_at: :desc) }

  def author_name
    user&.name || "Utilisateur supprimé"
  end
end
