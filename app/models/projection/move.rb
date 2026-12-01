# A planned change on one BI account (kind + bi_id, like bi_accounts): "assign" it to a user, a recruit or a team,
# put it back in the "reserve" to reassign, "drop" it (no longer followed by an AM) or "terminate" it (the client
# leaves: out of the study). original_am_email is the BO's AM when the change was made, to tell later whether the
# BO followed it or went another way. Each move belongs to one suivi (PortfolioSuivi): on the CSM side it changes the
# account's CSM, and original_am_email holds the BO's CSM.
class Projection::Move < ApplicationRecord
  ACTIONS = %w[assign reserve drop terminate].freeze

  belongs_to :user, optional: true
  belongs_to :recruit, class_name: "Projection::Recruit", optional: true
  belongs_to :team, class_name: "Projection::Team", optional: true
  belongs_to :created_by, class_name: "User", optional: true

  scope :for_suivi, ->(suivi) { where(suivi: suivi.to_s) }

  validates :suivi, inclusion: { in: PortfolioSuivi::KEYS }
  validates :action, inclusion: { in: ACTIONS }
  validates :bi_id, uniqueness: { scope: [ :suivi, :kind ] }
  validate :assign_has_one_target

  def key
    "#{kind}:#{bi_id}"
  end

  private

  def assign_has_one_target
    targets = [ user_id, recruit_id, team_id ].count(&:present?)
    if action == "assign"
      errors.add(:base, "Un compte attribué doit avoir un destinataire") unless targets == 1
    elsif targets.positive?
      errors.add(:base, "Seule une attribution a un destinataire")
    end
  end
end
