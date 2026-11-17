# One row of the "bi_zendesk" source of the Looker Studio report "BI - CSM": a CSM ticket as an "Entrant" event (at
# its creation date) or a "Sortant" one (at its resolution date), as CsmTicketStatsSync imports it. Read by the
# "Dashboard CSM" pages through CsmDashboard.
class CsmTicketEvent < ApplicationRecord
  ENTRANT = "Entrant".freeze
  SORTANT = "Sortant".freeze
  EQUIPES = [ "CSM Junior", "CSM Senior" ].freeze
  # Zendesk status of a ticket still in stock, as the report labels it ("Statut").
  STATUTS = { "new" => "Ouvert", "open" => "Ouvert", "pending" => "En attente", "hold" => "En pause" }.freeze
  NO_CLIENT = "Non renseigné".freeze

  def self.last_synced_at
    maximum(:synced_at)
  end
end
