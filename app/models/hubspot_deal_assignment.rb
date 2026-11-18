# The AM a deal of HubSpot's "Sales PRO" pipeline is handed to (see SalesProBoard), and who handed it over; then its
# onboarding by that AM ("Onboarding en cours"), step by step, with who moved it last, and the checks ticked on the way.
class HubspotDealAssignment < ApplicationRecord
  ONBOARDING_STEPS = [ "Onboarding à faire", "Onboarding en cours", "Onboarding fait" ].freeze
  DONE_STEP = ONBOARDING_STEPS.last
  # The checks of a card, all ticked before it can be DONE_STEP: { column => label }.
  CHECKS = { check_zendesk: "Attribution Zendesk", check_bo: "Attribution BO", check_setup: "Vérification du paramétrage",
             check_emails: "Envoi des mails" }.freeze

  belongs_to :user
  belongs_to :assigned_by, class_name: "User", optional: true
  belongs_to :onboarding_by, class_name: "User", optional: true

  validates :hubspot_deal_id, presence: true, uniqueness: true
  validates :onboarding_step, inclusion: { in: ONBOARDING_STEPS }
  validate :checks_done_when_onboarded

  def checks_done?
    CHECKS.keys.all? { |key| public_send(key) }
  end

  def checks_count
    CHECKS.keys.count { |key| public_send(key) }
  end

  private

  def checks_done_when_onboarded
    return if onboarding_step != DONE_STEP || checks_done?

    if will_save_change_to_onboarding_step?
      errors.add(:base, "Cochez tous les points de contrôle avant de passer en « #{DONE_STEP} ».")
    else
      errors.add(:base, "Un deal en « #{DONE_STEP} » garde tous ses points de contrôle : repassez-le d'abord en « #{ONBOARDING_STEPS[1]} ».")
    end
  end
end
