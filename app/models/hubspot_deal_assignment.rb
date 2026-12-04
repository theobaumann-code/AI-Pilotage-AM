# A deal to onboard and the AM it is handed to: a deal of HubSpot's "Sales PRO" pipeline (see SalesProBoard), or a
# card created by hand for an Inbound account HubSpot doesn't carry (source "inbound", no deal id). Then its onboarding
# by that AM ("Onboarding en cours"), step by step, with who moved it last, and the checks ticked on the way.
class HubspotDealAssignment < ApplicationRecord
  ONBOARDING_STEPS = [ "Onboarding à faire", "Onboarding en cours", "Mail en attente", "Onboarding fait" ].freeze
  DONE_STEP = ONBOARDING_STEPS.last
  # The steps a card reaches only once its onboarding appointment is dated ("Date rdv").
  DATED_STEPS = ONBOARDING_STEPS.last(2).freeze
  # The steps a card should not stay in for more than STALL_BUSINESS_DAYS business days: past them, it is stalled.
  STALL_STEPS = ONBOARDING_STEPS.first(2).freeze
  STALL_BUSINESS_DAYS = 5
  # The step where a card waits for its onboarding mails: without their date, it is stalled.
  MAIL_STEP = ONBOARDING_STEPS[2]
  # The checks of a card, all ticked before it can be DONE_STEP: { column => label }.
  CHECKS = { check_employees: "Intégration salariés", check_bo: "Attribution BO", check_setup: "Vérification du paramétrage",
             check_emails: "Envoi des mails" }.freeze
  SOURCES = %w[hubspot inbound].freeze
  # The origin filter of "Onboarding en cours": the HubSpot deals are the Outbound ones.
  ORIGINS = %w[Inbound Outbound].freeze

  belongs_to :user
  belongs_to :assigned_by, class_name: "User", optional: true
  belongs_to :onboarding_by, class_name: "User", optional: true
  # The CSM who follows the account beside its AM (User.csm_assignable), picked on the card; none until then. A deleted
  # CSM leaves the card without one (the foreign key nullifies).
  belongs_to :csm, class_name: "User", optional: true
  # The card's comments, newest first.
  has_many :notes, class_name: "OnboardingNote", dependent: :delete_all

  scope :inbound, -> { where(source: "inbound") }

  validates :source, inclusion: { in: SOURCES }
  validates :hubspot_deal_id, presence: true, uniqueness: true, unless: :inbound?
  validates :deal_name, presence: true, if: :inbound?
  validates :arr, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :onboarding_step, inclusion: { in: ONBOARDING_STEPS }
  validate :checks_done_when_onboarded
  validate :dated_when_past_the_appointment
  # Only someone with a role takes an onboarding - checked when the deal changes hands, so a card already held by
  # someone whose role was removed can still move on.
  validate :user_has_a_role, if: :will_save_change_to_user_id?
  validate :csm_in_csm_team, if: :will_save_change_to_csm_id?

  def inbound?
    source == "inbound"
  end

  # "Inbound" or "Outbound" (a HubSpot deal), as the origin filter reads it.
  def origin
    inbound? ? "Inbound" : "Outbound"
  end

  # The day the deal was handed to an AM (the card's creation), in Paris: the "Date d'assignation" filter's date.
  def assigned_on
    created_at.in_time_zone("Europe/Paris").to_date
  end

  def done?
    onboarding_step == DONE_STEP
  end

  def checks_done?
    CHECKS.keys.all? { |key| public_send(key) }
  end

  def checks_count
    CHECKS.keys.count { |key| public_send(key) }
  end

  # The day the card reached its step: its last move, or its creation if it never moved.
  def step_entered_on
    (onboarding_at || created_at).in_time_zone("Europe/Paris").to_date
  end

  # Late at its step (highlighted on "Onboarding en cours"): more than STALL_BUSINESS_DAYS business days in a STALL_STEP,
  # or waiting in MAIL_STEP without the date of its mails.
  def stalled?(today = Time.find_zone("Europe/Paris").today)
    return mail_sent_on.nil? if onboarding_step == MAIL_STEP

    STALL_STEPS.include?(onboarding_step) && BusinessDays.between(step_entered_on + 1, today) > STALL_BUSINESS_DAYS
  end

  private

  def user_has_a_role
    return if user.nil? || user.poste.present?

    errors.add(:base, "#{user.name} n'a pas de rôle : attribuez-lui un rôle avant de lui confier un onboarding.")
  end

  def csm_in_csm_team
    return if csm.nil? || User.csm_assignable.exists?(csm.id)

    errors.add(:base, "#{csm.name} ne peut pas être CSM : réservé à l'équipe CSM et aux AM.")
  end

  def checks_done_when_onboarded
    return if onboarding_step != DONE_STEP || checks_done?

    if will_save_change_to_onboarding_step?
      errors.add(:base, "Cochez tous les points de contrôle avant de passer en « #{DONE_STEP} ».")
    else
      errors.add(:base, "Un deal en « #{DONE_STEP} » garde tous ses points de contrôle : repassez-le d'abord en « #{ONBOARDING_STEPS[1]} ».")
    end
  end

  # "Mail en attente" and "Onboarding fait" follow the onboarding appointment: a card gets there only with its Date rdv,
  # and keeps it while there. Checked on those changes only, so a card already there without a date can still be edited.
  def dated_when_past_the_appointment
    return if date_rdv || !onboarding_step.in?(DATED_STEPS)

    if will_save_change_to_onboarding_step?
      errors.add(:base, "Renseignez la date du rdv d'onboarding avant de passer en « #{onboarding_step} ».")
    elsif will_save_change_to_date_rdv?
      errors.add(:base, "Un deal en « #{onboarding_step} » garde sa date de rdv d'onboarding.")
    end
  end
end
