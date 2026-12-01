# "Onboarding en cours", TAKT: the pace the remaining onboardings call for, against the pace actually kept.
#
# - Remaining: the onboardings in progress - every card handed to an AM (HubSpot or Inbound) not done yet, whatever
#   its HubSpot stage or close date - and, among the HubSpot deals no AM has yet, those awaiting the client's decision,
#   weighed by AppSetting#onboarding_pending_conversion_rate, those at GO (clients who said yes), weighed by
#   AppSetting#onboarding_go_conversion_rate, and those signed since AppSetting#onboarding_signed_since. The deals excluded in "Suivi de l'onboarding" (HubspotDealExclusion) don't count at all.
# - Required pace: remaining / business days left until AppSetting#onboarding_deadline; the takt is its inverse, the
#   business days available per onboarding.
# - Actual pace: the onboardings done over the last WINDOW business days.
# - Expected to date: the whole campaign (done + remaining) spread evenly over the business days from
#   onboarding_signed_since to the deadline - the cards that should be assigned by today, and done by today (those
#   assigned one onboarding delay earlier).
# - Each card is due AppSetting#onboarding_delay_days business days after its assignment (#due_on).
class OnboardingTakt
  WINDOW = 10

  attr_reader :setting, :today, :pending_count, :go_count, :remaining_signed, :in_progress_count, :remaining_inbound, :done_recently, :assigned_count, :done_count

  # board: SalesProBoard read since setting.onboarding_signed_since; assignments: every HubspotDealAssignment;
  # excluded_ids: the HubSpot ids of the excluded deals, left out of the board and of the assignments.
  def initialize(setting:, board:, assignments:, excluded_ids: [], today: Time.find_zone("Europe/Paris").today)
    @setting = setting
    @today = today
    excluded = excluded_ids.to_set
    assignments = assignments.reject { |a| a.hubspot_deal_id && excluded.include?(a.hubspot_deal_id) }
    done = assignments.select { |a| a.onboarding_step == HubspotDealAssignment::DONE_STEP }
    # A deal handed to an AM counts once, as their card - done, or in progress whatever its HubSpot stage or close date.
    assigned_ids = assignments.filter_map(&:hubspot_deal_id).to_set
    go = board.go_stage_ids.to_set
    signed = board.signed_stage_ids.to_set
    awaiting = board.pending_stage_ids.to_set
    pending = board.deals.reject { |d| assigned_ids.include?(d.id) || excluded.include?(d.id) }
    @go_count = pending.count { |d| go.include?(d.stage_id) }
    @pending_count = pending.count { |d| awaiting.include?(d.stage_id) }
    @remaining_signed = pending.count { |d| signed.include?(d.stage_id) && (d.close_date.nil? || d.close_date >= setting.onboarding_signed_since) }
    in_progress = assignments.reject { |a| a.onboarding_step == HubspotDealAssignment::DONE_STEP }
    @in_progress_count = in_progress.size
    @remaining_inbound = in_progress.count { |a| a.source == "inbound" }
    @assigned_count = assignments.size
    @done_count = done.size
    window_start = BusinessDays.subtract(today, WINDOW - 1)
    @done_recently = done.count { |a| a.onboarding_at && a.onboarding_at.in_time_zone("Europe/Paris").to_date.between?(window_start, today) }
  end

  def conversion_rate
    setting.onboarding_go_conversion_rate.to_i / 100.0
  end

  # The GO clients expected to sign.
  def remaining_go
    go_count * conversion_rate
  end

  def pending_conversion_rate
    setting.onboarding_pending_conversion_rate.to_f / 100.0
  end

  # The clients still deciding who are expected to sign.
  def remaining_pending
    pending_count * pending_conversion_rate
  end

  def remaining
    remaining_pending + remaining_go + remaining_signed + in_progress_count
  end

  # Every onboarding of the campaign: those done and those left.
  def campaign_total
    done_count + remaining
  end

  # The cards that should be assigned by today, and done by today, at an even pace from the start to the deadline.
  def expected_assigned
    campaign_total * elapsed_share(today)
  end

  def expected_done
    campaign_total * elapsed_share(BusinessDays.subtract(today, setting.onboarding_delay_days))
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

  # The share of the campaign's business days gone by `date` included (0 before the start, 1 from the deadline).
  def elapsed_share(date)
    start = setting.onboarding_signed_since
    total = BusinessDays.between(start, deadline)
    return 1.0 unless total.positive?

    BusinessDays.between(start, [ date, deadline ].min).fdiv(total)
  end

  def due_on(assignment)
    BusinessDays.add(assignment.created_at.in_time_zone("Europe/Paris").to_date, setting.onboarding_delay_days)
  end

  def late?(assignment)
    assignment.onboarding_step != HubspotDealAssignment::DONE_STEP && today > due_on(assignment)
  end
end
