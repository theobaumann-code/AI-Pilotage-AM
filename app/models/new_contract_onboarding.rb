# "Démarches de renouvellement" (see ResiliationsEnAttenteController): the set-up of a company's new contracts - its
# produits renewed as a "Nouveau contrat" - step by step, with who moved it last. One card per company: a company
# with no row is still at the first step.
class NewContractOnboarding < ApplicationRecord
  # "Fichier Sales créé": the file is done but OSP has not picked up the projects yet, so no signature is pending.
  STEPS = [ "Fichier Sales à créer", "Fichier Sales créé", "Signature en attente", "Nouveau contrat signé", "Contrat onboardé" ].freeze

  belongs_to :company
  belongs_to :user, optional: true

  validates :company_id, uniqueness: true
  validates :step, inclusion: { in: STEPS }
end
