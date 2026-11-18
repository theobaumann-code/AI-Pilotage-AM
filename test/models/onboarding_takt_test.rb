require "test_helper"

# The TAKT of "Onboarding en cours": remaining onboardings, required and actual pace, projected end, late cards.
class OnboardingTaktTest < ActiveSupport::TestCase
  TODAY = Date.new(2026, 11, 18) # a Wednesday
  Board = Struct.new(:deals, :go_stage_ids, :signed_stage_ids)
  Deal = Struct.new(:id, :stage_id, :close_date)
  Assignment = Struct.new(:hubspot_deal_id, :onboarding_step, :onboarding_at, :created_at)

  def setting(**overrides)
    AppSetting.new({ onboarding_delay_days: 10, onboarding_deadline: Date.new(2026, 12, 31),
                     onboarding_signed_since: Date.new(2026, 11, 1) }.merge(overrides))
  end

  def done(id, on)
    Assignment.new(id, HubspotDealAssignment::DONE_STEP, Time.zone.parse("#{on} 10:00"), Time.zone.parse("2026-11-02 09:00"))
  end

  def takt(assignments: [ done("go3", "2026-11-17"), done("old", "2026-11-09") ], **settings)
    board = Board.new([ Deal.new("go1", "go"), Deal.new("go2", "go"), Deal.new("go3", "go"),
                        Deal.new("s1", "won", Date.new(2026, 11, 10)), Deal.new("s2", "resil", nil),
                        Deal.new("s3", "won", Date.new(2026, 10, 20)), Deal.new("x", "attente") ],
                      [ "go" ], [ "won", "resil" ])
    OnboardingTakt.new(setting: setting(**settings), board: board, assignments: assignments, today: TODAY)
  end

  test "counts the GO and signed deals left, less the done ones and the signed before the start" do
    t = takt
    assert_equal [ 2, 2, 4 ], [ t.remaining_go, t.remaining_signed, t.remaining ]
    assert_equal 32, t.business_days_left
    assert_in_delta 0.125, t.required_pace
    assert_in_delta 8.0, t.takt
  end

  test "compares the pace kept over the last ten business days with the required one" do
    t = takt
    assert_equal 2, t.done_recently
    assert_in_delta 0.2, t.actual_pace
    assert_equal :ahead, t.status
    assert_equal Date.new(2026, 12, 16), t.projected_end
    assert_equal 11, t.margin_days

    late = takt(assignments: [ done("go3", "2026-10-01") ])
    assert_equal :late, late.status
    assert_nil late.projected_end
    assert_nil late.margin_days

    behind = takt(onboarding_deadline: Date.new(2026, 12, 1))
    assert_equal :late, behind.status, "0.2 a day where 4 in 10 days need 0.4"
    assert_equal(-11, behind.margin_days)
    assert_equal :overdue, takt(onboarding_deadline: Date.new(2026, 11, 17)).status
  end

  test "dates each card's onboarding from its assignment, in business days" do
    t = takt
    fresh = Assignment.new("a", "Onboarding à faire", nil, Time.zone.parse("2026-11-14 12:00")) # a Saturday
    assert_equal Date.new(2026, 11, 30), t.due_on(fresh)
    assert_not t.late?(fresh)
    old = Assignment.new("b", "Onboarding en cours", nil, Time.zone.parse("2026-11-02 09:00"))
    assert_equal Date.new(2026, 11, 16), t.due_on(old)
    assert t.late?(old)
    assert_not t.late?(done("c", "2026-11-17")), "a done onboarding is never late"
    assert_equal Date.new(2026, 11, 23), takt(onboarding_delay_days: 5).due_on(fresh)
  end
end
