# "Onboarding en cours", TAKT: the pace the remaining onboardings call for, against the pace actually kept.
#
# - Remaining: the HubSpot deals at GO (clients who said yes) and the deals signed since
#   AppSetting#onboarding_signed_since, less those whose onboarding is done here.
# - Required pace: remaining / business days left until AppSetting#onboarding_deadline; the takt is its inverse, the
#   business days available per onboarding.
# - Actual pace: the onboardings done over the last WINDOW business days.
# - Each card is due AppSetting#onboarding_delay_days business days after its assignment (#due_on).
class OnboardingTakt
  WINDOW = 10

  attr_reader :setting, :today, :remaining_go, :remaining_signed, :done_recently

  # board: SalesProBoard read since setting.onboarding_signed_since; assignments: every HubspotDealAssignment.
  def initialize(setting:, board:, assignments:, today: Time.find_zone("Europe/Paris").today)
    @setting = setting
    @today = today
    done_ids = assignments.select { |a| a.onboarding_step == HubspotDealAssignment::DONE_STEP }.map(&:hubspot_deal_id).to_set
    go = board.go_stage_ids.to_set
    signed = board.signed_stage_ids.to_set
    pending = board.deals.reject { |d| done_ids.include?(d.id) }
    @remaining_go = pending.count { |d| go.include?(d.stage_id) }
    @remaining_signed = pending.count { |d| signed.include?(d.stage_id) && (d.close_date.nil? || d.close_date >= setting.onboarding_signed_since) }
    window_start = BusinessDays.subtract(today, WINDOW - 1)
    @done_recently = assignments.count do |a|
      a.onboarding_step == HubspotDealAssignment::DONE_STEP && a.onboarding_at &&
        a.onboarding_at.in_time_zone("Europe/Paris").to_date.between?(window_start, today)
    end
  end

  def remaining
    remaining_go + remaining_signed
  end

  def deadline
    setting.onboarding_deadline
  end

  def business_days_left
    BusinessDays.between(today, deadline)
  end

  # Onboardings to finish per business day; nil once the deadline has passed.
  def required_pace
    business_days_left.positive? ? remaining.fdiv(business_days_left) : nil
  end

  # Business days available per onboarding; nil with nothing left to onboard or no day left.
  def takt
    remaining.positive? && business_days_left.positive? ? business_days_left.fdiv(remaining) : nil
  end

  def actual_pace
    done_recently.fdiv(WINDOW)
  end

  # When the remaining onboardings would be done at the actual pace; nil at a standstill.
  def projected_end
    return today if remaining.zero?
    return nil unless actual_pace.positive?

    BusinessDays.add(today, (remaining / actual_pace).ceil)
  end

  # Business days of margin before the deadline at the actual pace (negative: late); nil at a standstill.
  def margin_days
    finish = projected_end
    return nil unless finish

    finish <= deadline ? BusinessDays.between(finish, deadline) - 1 : -(BusinessDays.between(deadline, finish) - 1)
  end

  # :done, :ahead, :late or :overdue (deadline passed with onboardings left).
  def status
    return :done if remaining.zero?
    return :overdue unless business_days_left.positive?

    actual_pace >= required_pace ? :ahead : :late
  end

  def due_on(assignment)
    BusinessDays.add(assignment.created_at.in_time_zone("Europe/Paris").to_date, setting.onboarding_delay_days)
  end

  def late?(assignment)
    assignment.onboarding_step != HubspotDealAssignment::DONE_STEP && today > due_on(assignment)
  end
end
