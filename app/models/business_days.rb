# Business days (Monday to Friday) for the onboarding deadlines. French public holidays are not taken off.
module BusinessDays
  module_function

  def business_day?(date)
    !date.saturday? && !date.sunday?
  end

  # The business days from `from` to `to`, both included; 0 when `to` is before `from`.
  def between(from, to)
    return 0 if to < from

    (from..to).count { |d| business_day?(d) }
  end

  # The date `days` business days after `date` (a weekend date first moves to the next Monday).
  def add(date, days)
    date += 1 until business_day?(date)
    days.times do
      date += 1
      date += 1 until business_day?(date)
    end
    date
  end

  # The date `days` business days before `date`.
  def subtract(date, days)
    days.times do
      date -= 1
      date -= 1 until business_day?(date)
    end
    date
  end
end
