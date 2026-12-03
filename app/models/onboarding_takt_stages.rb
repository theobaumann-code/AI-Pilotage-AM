# "Onboarding en cours > TAKT par étape" (admins): the cards dated each business day of the campaign, from
# AppSetting#onboarding_signed_since to AppSetting#onboarding_deadline, at each step of the onboarding:
# - attribution: the day the deal was handed to an AM (the card's creation);
# - rdv: its onboarding appointment ("Date rdv" on the card);
# - mails: the day its onboarding mails were sent ("Envoi des mails" on the card).
# Each day is held against the TAKT, the onboardings to make per business day (OnboardingTakt#required_pace, rounded up
# as "Onboarding en cours" shows it): a day gone by, today included, with fewer cards is under the TAKT. A date on a
# weekend counts on the next Monday; one outside the campaign in no column (#outside).
# Each step comes some business days after the one before (AppSetting#onboarding_rdv_lag_days, then
# #onboarding_mail_lag_days): the step keeps the same TAKT, but its expected count is the attribution's that many days
# earlier, and its first days of campaign, before any card could reach it, are never under the TAKT.
class OnboardingTaktStages
  Stage = Struct.new(:key, :title, :hint, :lag, :by_day, :outside, keyword_init: true)

  STAGES = {
    attribution: [ "Attribution des deals", "date d'attribution du deal à un AM", ->(a) { a.created_at.in_time_zone("Europe/Paris").to_date } ],
    rdv: [ "Onboarding par jour", "« Date rdv » de la carte", ->(a) { a.date_rdv } ],
    mails: [ "Envoi des mails", "« Envoi des mails » de la carte", ->(a) { a.mail_sent_on } ]
  }.freeze

  attr_reader :days, :target, :today, :stages

  def initialize(takt:, assignments:)
    @today = takt.today
    @days = []
    day = BusinessDays.add(takt.setting.onboarding_signed_since, 0)
    while day <= takt.deadline
      @days << day
      day = BusinessDays.add(day, 1)
    end
    pace = takt.required_pace
    @target = pace && (pace - 1e-9).ceil
    @takt = takt
    lags = { attribution: 0, rdv: takt.setting.onboarding_rdv_lag_days }
    lags[:mails] = lags[:rdv] + takt.setting.onboarding_mail_lag_days
    columns = @days.to_set
    @stages = STAGES.map do |key, (title, hint, date_of)|
      dated = assignments.filter_map { |a| (d = date_of.call(a)) && [ BusinessDays.add(d, 0), a ] }
      by_day = dated.group_by(&:first).transform_values { |pairs| pairs.map(&:last).sort_by { |a| a.deal_name.to_s.downcase } }
      Stage.new(key: key, title: title, hint: hint, lag: lags[key], by_day: by_day, outside: dated.count { |d, _| !columns.include?(d) })
    end
  end

  def count(stage, day)
    stage.by_day.fetch(day, []).size
  end

  # A day gone by (today included) with fewer cards than the TAKT.
  def under?(stage, day)
    !target.nil? && day <= today && day >= first_day(stage) && count(stage, day) < target
  end

  def under_days(stage)
    days.count { |day| under?(stage, day) }
  end

  # The cards dated on the days gone by (today included)...
  def done(stage)
    days.select { |day| day <= today }.sum { |day| count(stage, day) }
  end

  # ...against the cards expected by today: the whole campaign (done + remaining) spread evenly over its business days,
  # as "Onboarding en cours" shows it (OnboardingTakt#expected_assigned), shifted by the step's lag.
  def expected(stage)
    (@takt.campaign_total * @takt.elapsed_share(BusinessDays.subtract(today, stage.lag))).round
  end

  # The first day of the campaign a card can reach the step.
  def first_day(stage)
    days.first && BusinessDays.add(days.first, stage.lag)
  end
end
