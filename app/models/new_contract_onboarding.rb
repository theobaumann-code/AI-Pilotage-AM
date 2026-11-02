# "Suivi des résiliations" (see ResiliationsEnAttenteController): the set-up of a produit renewed as a
# "Nouveau contrat", step by step, with who moved it last. A produit with no row is still at the first step.
class NewContractOnboarding < ApplicationRecord
  STEPS = [ "Fichier Sales à créer", "Signature en attente", "Nouveau contrat signé", "Contrat onboardé" ].freeze

  belongs_to :deal
  belongs_to :user, optional: true

  validates :deal_id, uniqueness: true
  validates :step, inclusion: { in: STEPS }
end
