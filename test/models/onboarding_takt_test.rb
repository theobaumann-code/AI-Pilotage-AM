require "test_helper"

# The TAKT of "Onboarding en cours": remaining onboardings, required and actual pace, projected end, late cards.
class OnboardingTaktTest < ActiveSupport::TestCase
  TODAY = Date.new(2026, 11, 18) # a Wednesday
  Board = Struct.new(:deals, :go_stage_ids, :signed_stage_ids, :pending_stage_ids)
  Deal = Struct.new(:id, :stage_id, :close_date)
  Assignment = Struct.new(:hubspot_deal_id, :onboarding_step, :onboarding_at, :created_at, :source)

  def setting(**overrides)
    AppSetting.new({ onboarding_delay_days: 10, onboarding_deadline: Date.new(2026, 12, 31),
                     onboarding_signed_since: Date.new(2026, 11, 1) }.merge(overrides))
  end

  def done(id, on)
    Assignment.new(id, HubspotDealAssignment::DONE_STEP, Time.zone.parse("#{on} 10:00"), Time.zone.parse("2026-11-02 09:00"), "hubspot")
  end

  def takt(assignments: [ done("go3", "2026-11-17"), done("old", "2026-11-09") ], pending_stage_ids: [], excluded_ids: [], **settings)
    board = Board.new([ Deal.new("go1", "go"), Deal.new("go2", "go"), Deal.new("go3", "go"),
                        Deal.new("s1", "won", Date.new(2026, 11, 10)), Deal.new("s2", "resil", nil),
                        Deal.new("s3", "won", Date.new(2026, 10, 20)), Deal.new("x", "attente") ],
                      [ "go" ], [ "won", "resil" ], pending_stage_ids)
    OnboardingTakt.new(setting: setting(**settings), board: board, assignments: assignments, excluded_ids: excluded_ids, today: TODAY)
  end

  test "counts the GO deals at their conversion rate, the signed and the Inbound cards left, less the done ones" do
    t = takt
    assert_equal [ 2, 2, 0 ], [ t.go_count, t.remaining_signed, t.remaining_inbound ]
    assert_in_delta 1.9, t.remaining_go, 1e-9, "2 GO at 95 %"
    assert_in_delta 3.9, t.remaining, 1e-9
    assert_equal 32, t.business_days_left
    assert_in_delta 3.9 / 32, t.required_pace
    assert_in_delta 32 / 3.9, t.takt

    inbound = Assignment.new(nil, "Onboarding en cours", nil, Time.zone.parse("2026-11-16 09:00"), "inbound")
    inbound_done = done(nil, "2026-11-17").tap { |a| a.source = "inbound" }
    with_inbound = takt(assignments: [ done("go3", "2026-11-17"), inbound, inbound_done ], onboarding_go_conversion_rate: 50)
    assert_equal 1, with_inbound.remaining_inbound, "a done Inbound card is no longer left"
    assert_in_delta 1.0 + 2 + 1, with_inbound.remaining, 1e-9
  end

  test "counts every card in progress with an AM once, whatever its HubSpot stage or close date" do
    ongoing = ->(id) { Assignment.new(id, "Onboarding en cours", nil, Time.zone.parse("2026-11-16 09:00"), "hubspot") }
    # go1 at GO and s1 signed: theirs now, they count whole and no longer among the deals without an AM; "gone" left the
    # followed stages (or was signed before the start) yet is still to onboard.
    t = takt(assignments: [ done("go3", "2026-11-17"), ongoing.call("go1"), ongoing.call("s1"), ongoing.call("gone") ])
    assert_equal [ 1, 1, 3 ], [ t.go_count, t.remaining_signed, t.in_progress_count ]
    assert_in_delta 0.95 + 1 + 3, t.remaining, 1e-9
  end

test "leaves the excluded deals out, on the board and among the assignments" do
  t = takt(excluded_ids: [ "go1", "s1", "go3" ])
  assert_equal [ 1, 1 ], [ t.go_count, t.remaining_signed ]
  assert_equal [ 1, 1 ], [ t.assigned_count, t.done_count ], "the done card of an excluded deal no longer counts"
  assert_in_delta 0.95 + 1, t.remaining, 1e-9
end

test "counts the deals awaiting the client's decision at their own conversion rate" do
  t = takt(pending_stage_ids: [ "attente" ])
  assert_equal 1, t.pending_count
  assert_in_delta 0.486, t.remaining_pending, 1e-9, "1 deal at 48,6 %"
  assert_in_delta 3.9 + 0.486, t.remaining, 1e-9
  assert_in_delta 0.25, takt(pending_stage_ids: [ "attente" ], onboarding_pending_conversion_rate: 25).remaining_pending, 1e-9
end

test "tells how many cards should be assigned and done by today at an even pace" do
    t = takt
    assert_equal [ 2, 2 ], [ t.assigned_count, t.done_count ]
    assert_in_delta 5.9, t.campaign_total, 1e-9
    assert_in_delta 5.9 * 13 / 44, t.expected_assigned, 1e-9, "13 of the campaign's 44 business days gone"
    assert_in_delta 5.9 * 3 / 44, t.expected_done, 1e-9, "assigned 10 business days ago: 3 days gone then"
    assert_in_delta 5.9, takt(onboarding_deadline: Date.new(2026, 11, 10)).expected_assigned, 1e-9, "the whole campaign once the deadline is past"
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
    fresh = Assignment.new("a", "Onboarding à faire", nil, Time.zone.parse("2026-11-14 12:00"), "hubspot") # a Saturday
    assert_equal Date.new(2026, 11, 30), t.due_on(fresh)
    assert_not t.late?(fresh)
    old = Assignment.new("b", "Onboarding en cours", nil, Time.zone.parse("2026-11-02 09:00"), "hubspot")
    assert_equal Date.new(2026, 11, 16), t.due_on(old)
    assert t.late?(old)
    assert_not t.late?(done("c", "2026-11-17")), "a done onboarding is never late"
    assert_equal Date.new(2026, 11, 23), takt(onboarding_delay_days: 5).due_on(fresh)
  end
end
