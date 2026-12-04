class User < ApplicationRecord
  # Access is provisioned by admins; Google is the only authentication strategy.
  devise :omniauthable, omniauth_providers: [ :google_oauth2 ]

  normalizes :email, with: ->(email) { email.strip.downcase }
  validates :email, presence: true, uniqueness: { case_sensitive: false }, format: { with: Devise.email_regexp }

  # Invalidate old password sessions, and SSO sessions after an email/access change.
  def authenticatable_salt
    "google-sso:#{email}:#{active?}:#{updated_at&.utc&.iso8601(6)}"
  end

  def sync_to_google_sheets
    GoogleSheetsSyncJob.enqueue
  end

  validates :name, presence: true

  # The Google Sheet export denormalizes each produit's AM name onto its row - a rename doesn't touch any
  # ProduitDeal itself, so it needs its own trigger to keep the sheet current.
  after_commit :sync_to_google_sheets, if: :saved_change_to_name?

  has_many :companies, dependent: :restrict_with_error
  # dependent: :restrict_with_error - mirrors the "one company = one AM" invariant: an AM with an active
  # portfolio can't simply be deleted (unlike the original's blind wipe); reassign or deactivate instead.
  # A deleted AM's signed HubSpot deals go back to "à attribuer" on the Sales PRO board.
  has_many :hubspot_deal_assignments, dependent: :destroy
  # "Démarches de renouvellement": the AM who follows this AM's cards while they are away or gone, the companies
  # keeping their owner (and so their NRR). See #handles?.
  belongs_to :transition_user, class_name: "User", optional: true
  has_many :transition_for, class_name: "User", foreign_key: :transition_user_id, inverse_of: :transition_user,
    dependent: :nullify
  validate :transition_user_assignable, if: :transition_user_id_changed?

  # Two independent things describe a user:
  # - their RÔLE in the organisation ("poste": AM, KAM, TL AM...), which drives the business side - account ceilings,
  #   who carries a portfolio in "Attribution portefeuille", the "Équipe" filters, who can be "référent";
  # - their ACCÈS to this site (Admin / Utilisateur / Lecteur, stored as the `admin` / `reader` flags), which alone
  #   decides what they may see and change.
  # A role only suggests an access when someone is created (DEFAULT_ACCESS_BY_ROLE); it never changes it afterwards.
  # The AMs, by market: three roles since November 2026, where there used to be a single "AM".
  POSTE_AM_SMALL = "AM Small Market".freeze
  POSTE_AM_MID = "AM Mid Market".freeze
  POSTE_AM_SENIOR = "AM Senior".freeze
  POSTES_AM = [ POSTE_AM_SMALL, POSTE_AM_MID, POSTE_AM_SENIOR ].freeze
  # The AM role a newcomer gets, and the one the former "AM" stands for.
  POSTE_AM = POSTE_AM_SMALL
  LEGACY_POSTE_AM = "AM".freeze
  # The AM team of the "Équipe" filters: the three AM roles and the team leads (see team_label).
  TEAM_AM = "AM".freeze
  # The KAMs, by seniority: KAM Junior and KAM Senior since November 2026, beside "KAM". All three are the KAM team.
  POSTE_KAM_JUNIOR = "KAM Junior".freeze
  POSTE_KAM = "KAM".freeze
  POSTE_KAM_SENIOR = "KAM Senior".freeze
  POSTES_KAM = [ POSTE_KAM_JUNIOR, POSTE_KAM, POSTE_KAM_SENIOR ].freeze
  POSTE_TL_AM = "TL AM".freeze
  POSTE_TL_CSM = "TL Customer Care".freeze
  POSTE_HEAD_CSM = "Head of CSM".freeze
  POSTE_CSM = "CSM".freeze
  # A CSM-only role, like the CSMs: follows accounts as CSM, never as AM.
  POSTE_USER_CARE_EXPERT = "User Care Expert".freeze
  # The roles that are never anyone's AM: kept out of the AM lists (see assignable).
  POSTES_CSM_ONLY = [ POSTE_CSM, POSTE_USER_CARE_EXPERT ].freeze
  POSTES = [ *POSTES_AM, *POSTES_KAM, POSTE_TL_AM, POSTE_TL_CSM, POSTE_HEAD_CSM, POSTE_CSM, POSTE_USER_CARE_EXPERT ].freeze
  ROLE_KEYS = { POSTE_AM_SMALL => :am_small, POSTE_AM_MID => :am_mid, POSTE_AM_SENIOR => :am_senior, POSTE_KAM_JUNIOR => :kam_junior,
                POSTE_KAM => :kam, POSTE_KAM_SENIOR => :kam_senior,
                POSTE_TL_AM => :tl_am, POSTE_TL_CSM => :tl_csm, POSTE_HEAD_CSM => :head_csm, POSTE_CSM => :csm,
                POSTE_USER_CARE_EXPERT => :user_care_expert }.freeze
  AM_ROLES = %i[am_small am_mid am_senior].freeze
  KAM_ROLES = %i[kam_junior kam kam_senior].freeze
  NO_ROLE_LABEL = "Sans rôle".freeze

  ACCESS_ADMIN = "Admin".freeze
  ACCESS_USER = "Utilisateur".freeze
  ACCESS_READER = "Lecteur".freeze
  ACCESS_LEVELS = [ ACCESS_ADMIN, ACCESS_USER, ACCESS_READER ].freeze
  # The access pre-filled for a newcomer of that role - only a suggestion: an explicit access always wins.
  DEFAULT_ACCESS_BY_ROLE = { POSTE_TL_AM => ACCESS_ADMIN, POSTE_HEAD_CSM => ACCESS_ADMIN, POSTE_CSM => ACCESS_READER,
                             POSTE_USER_CARE_EXPERT => ACCESS_READER }.freeze

  # Default maximum number of client accounts one person can carry, by role - an unlisted role (AM Small or Mid Market,
  # no role...) gets the default. Admins change them in "Gestion des droits" (AccountLimit).
  DEFAULT_ACCOUNT_LIMIT = 54
  # A User Care Expert is not an AM: no AM account at all, so that one the BO names as AM shows up over their ceiling.
  ACCOUNT_LIMITS = { am_senior: 45, kam_junior: 35, kam: 35, kam_senior: 35, tl_am: 9, tl_csm: 24, head_csm: 4, user_care_expert: 0 }.freeze

  # Who carries a portfolio of their own (listed in "Attribution portefeuille" even without any account yet).
  PORTFOLIO_ROLES = [ *AM_ROLES, *KAM_ROLES, :tl_am, :tl_csm, :head_csm ].freeze
  # Who carries a CSM portfolio of their own (the CSM side of "Attribution portefeuille"): the CSMs, and every AM and
  # manager, who also follows a few accounts as CSM by default. Never a KAM.
  CSM_PORTFOLIO_ROLES = [ :csm, :user_care_expert, *AM_ROLES, :tl_am, :tl_csm, :head_csm ].freeze
  # Ceiling of CSM accounts, by role - kept apart from ACCOUNT_LIMITS, the AM side. An AM or any other role gets the
  # default; a KAM none at all, so that a KAM the BO names as CSM shows up over their ceiling.
  CSM_DEFAULT_ACCOUNT_LIMIT = 20
  CSM_ACCOUNT_LIMITS = { csm: 50, user_care_expert: 40, kam_junior: 0, kam: 0, kam_senior: 0, tl_am: 8, tl_csm: 8, head_csm: 4 }.freeze

  scope :active, -> { where(active: true) }
  # Admins and KAMs - the managers who can be named "référent" on an at-risk company.
  scope :managers, -> { where(admin: true).or(where(poste: POSTES_KAM)) }
  # Everyone who can own a portfolio or be picked in a table filter/select: active users minus "lecteurs", who only
  # sign in to consult, and minus CSMs and User Care Experts, who are never anyone's AM (they are matched to the BO by e-mail for the CSM
  # portfolios of "Attribution portefeuille") - both would just make those lists longer.
  scope :assignable, -> { active.where(reader: false).where("users.poste IS NULL OR users.poste NOT IN (?)", POSTES_CSM_ONLY) }
  # Who can be handed an onboarding ("Onboarding en cours", "Pipeline Sales PRO"): the assignable people with a role -
  # someone without a role never takes one.
  scope :onboardable, -> { assignable.where.not(poste: nil) }
  # The CSM team.
  POSTES_CSM_TEAM = [ POSTE_CSM, POSTE_USER_CARE_EXPERT, POSTE_TL_CSM, POSTE_HEAD_CSM ].freeze
  # Who can be named CSM of an onboarding card ("Onboarding en cours"): the CSM team - lecteurs too, as a CSM is one by
  # default - and the AMs, who also follow accounts as CSM.
  POSTES_CSM_ASSIGNABLE = [ *POSTES_CSM_TEAM, *POSTES_AM ].freeze
  scope :csm_assignable, -> { active.where(poste: POSTES_CSM_ASSIGNABLE) }

  validates :poste, inclusion: { in: POSTES }, allow_nil: true
  validates :arr_tier, inclusion: { in: ArrTier::KEYS }, allow_nil: true
  validates :expected_arr, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validate :reader_owns_no_company, if: :read_only?
  before_validation :apply_creation_defaults, on: :create
  # The access is a single level: never admin and lecteur at once.
  before_save { self.reader = false if admin? }

  def active_for_authentication?
    super && active?
  end

  def inactive_message
    active? ? super : :deactivated
  end

  # The organisation role, as a symbol (:am_small, :am_mid, :am_senior, :kam, :tl_am, :tl_csm, :head_csm, :csm), or nil
  # for someone with none
  # (an admin from outside the teams, a lecteur from management...).
  def role
    ROLE_KEYS[poste]
  end

  def role_label
    poste.presence || NO_ROLE_LABEL
  end

  # Assignable like any other attribute (user.update(role: "KAM")): one of POSTES - the former "AM" read as POSTE_AM -,
  # anything else meaning "no role". Leaves the access untouched - see access=.
  def role=(label)
    @role_assigned = true
    label = label.to_s
    label = POSTE_AM if label == LEGACY_POSTE_AM
    self.poste = POSTES.include?(label) ? label : nil
  end

  def kam?
    KAM_ROLES.include?(role)
  end

  # One of the three AM roles (Small Market, Mid Market, Senior).
  def am?
    AM_ROLES.include?(role)
  end

  def access
    return ACCESS_ADMIN if admin?
    return ACCESS_READER if reader?
    ACCESS_USER
  end

  # One of ACCESS_LEVELS; anything else means "Utilisateur", the safe default.
  def access=(label)
    @access_assigned = true
    label = label.to_s
    self.admin = (label == ACCESS_ADMIN)
    self.reader = (label == ACCESS_READER)
  end

  # What the sidebar shows under a name: the role, plus the access when it isn't the ordinary one
  # ("TL AM · Admin", "CSM · Lecteur", "AM"); the access alone for someone without a role.
  def profile_label
    return access if poste.blank?
    access == ACCESS_USER ? poste : "#{poste} · #{access}"
  end

  # The "Équipe" a user belongs to in the Équipe filters (AM / KAM / Sans rôle): the team leads sit with the AMs.
  def team_label
    return NO_ROLE_LABEL if role.nil?
    kam? ? POSTE_KAM : TEAM_AM
  end

  # Their ceiling of AM accounts, as set in "Gestion des droits" (AccountLimit).
  def account_limit
    AccountLimit.for("am", role)
  end

  # The tier of ARR expected of them (ArrTier): their own, or their role's (none for a team lead).
  def effective_arr_tier
    arr_tier.presence || ArrTier::BY_ROLE[role]
  end

  # The ARR expected of them: their own amount, or their tier's in `amounts` (ArrTier.amounts); nil without either.
  def expected_arr_amount(amounts = ArrTier.amounts)
    expected_arr || amounts[effective_arr_tier]
  end

  # A "lecteur" can sign in and look at everything but change nothing - enforced server-side for every
  # non-GET request (see ApplicationController#block_read_only_users!), not just by hiding buttons.
  def read_only?
    reader?
  end

  # The gate for everything admin-only (ApplicationController#require_admin! and every current_user.privileged?
  # check): the access alone decides it, whatever the role.
  def privileged?
    admin?
  end

  # Who can be named "référent" on an at-risk company: admins, and KAMs whatever their access.
  def manager?
    admin? || kam?
  end

  # Whether this user follows the cards of `owner` in "Démarches de renouvellement": their own, or those of an AM
  # who named them transition AM.
  def handles?(owner)
    owner.present? && (owner.id == id || owner.transition_user_id == id)
  end

  private

  def transition_user_assignable
    return if transition_user.nil?
    return errors.add(:transition_user, "ne peut pas être l'AM lui-même") if transition_user_id == id
    errors.add(:transition_user, "doit être un utilisateur actif non lecteur") unless User.assignable.exists?(transition_user_id)
  end

  # A newcomer created without an explicit access gets the one their role suggests; one created without a role is an
  # AM unless they come in as admin or lecteur - the usual case.
  def apply_creation_defaults
    explicit_access = @access_assigned || will_save_change_to_admin? || will_save_change_to_reader?
    self.poste = POSTE_AM if poste.nil? && !@role_assigned && !admin? && !reader?
    self.access = DEFAULT_ACCESS_BY_ROLE.fetch(poste, ACCESS_USER) unless explicit_access
  end

  def reader_owns_no_company
    return unless companies.exists?
    errors.add(:base, "Un lecteur ne peut pas avoir de clients : réassignez d'abord les clients de #{name}.")
  end
end
