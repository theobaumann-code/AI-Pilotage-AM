# A fictitious person the projection plans to have next campaign. Their role sets their account ceiling, like a
# real user's. They can take over accounts that already have a holder in the BO, never the unassigned ones. Each
# belongs to one suivi's projection (PortfolioSuivi), with the roles of that side.
class Projection::Recruit < ApplicationRecord
  AM_ROLES = { User::POSTE_AM_SMALL => :am_small, User::POSTE_AM_MID => :am_mid, User::POSTE_AM_SENIOR => :am_senior }.freeze
  ROLES = { **AM_ROLES, User::POSTE_KAM_JUNIOR => :kam_junior, "KAM" => :kam, User::POSTE_KAM_SENIOR => :kam_senior, "TL AM" => :tl_am, "TL Customer Care" => :tl_csm, "Head of CSM" => :head_csm }.freeze
  CSM_ROLES = { "CSM" => :csm, User::POSTE_USER_CARE_EXPERT => :user_care_expert, **AM_ROLES, "TL AM" => :tl_am, "TL Customer Care" => :tl_csm, "Head of CSM" => :head_csm }.freeze

  has_many :moves, class_name: "Projection::Move", dependent: :delete_all

  scope :for_suivi, ->(suivi) { where(suivi: suivi.to_s) }

  normalizes :name, with: ->(name) { name.to_s.strip }
  validates :name, presence: true
  validates :suivi, inclusion: { in: PortfolioSuivi::KEYS }
  validates :role, inclusion: { in: ->(recruit) { roles_for(recruit.suivi).keys } }

  def self.roles_for(suivi)
    suivi.to_s == "csm" ? CSM_ROLES : ROLES
  end

  def account_limit
    PortfolioSuivi.new(suivi).account_limit(self.class.roles_for(suivi).fetch(role))
  end
end
