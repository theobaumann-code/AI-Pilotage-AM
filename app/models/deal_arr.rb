# The ARR a HubSpot deal is expected to bring, as estimated by Analytics and written on the deal by its sync ("KAM
# Éligible" shows instead, for a signed account, the ARR "ARR et primes" retains: ArrEtPrimes.group_arr, retained?):
# arr_total, the sum of arr_sante (Santé) and arr_prevoyance (Prévoyance), in euros. Below its threshold, a deal is left out of the onboarding follow-up on its own (SalesProBoard::Deal#auto_excluded?): 4 800 €, or
# 3 000 € for an account with only one of the two risks. A deal not estimated, or already handed to an AM, is kept.
class DealArr
  MIN = 4_800
  MIN_SINGLE_RISK = 3_000
  PROPERTIES = %w[arr_total arr_sante arr_prevoyance].freeze

  attr_reader :total, :sante, :prevoyance, :retained_year

  # From a HubSpot deal's properties (strings, possibly empty).
  def self.from(properties)
    properties ||= {}
    new(total: euros(properties["arr_total"]), sante: euros(properties["arr_sante"]),
        prevoyance: euros(properties["arr_prevoyance"]))
  end

  def self.euros(value)
    Float(value.to_s) if value.present?
  rescue ArgumentError
    nil
  end

  # retained_year: the ARR is the one "ARR et primes" retains for the signed contracts of that year (ArrEtPrimes.group_arr),
  # not the estimate written on HubSpot.
  def initialize(total: nil, sante: nil, prevoyance: nil, retained_year: nil)
    @total = total
    @sante = sante
    @prevoyance = prevoyance
    @retained_year = retained_year
  end

  def retained?
    !retained_year.nil?
  end

  def estimated?
    !total.nil?
  end

  # { "Santé" => amount, "Prévoyance" => amount }, the risks carrying ARR only.
  def risks
    { "Santé" => sante, "Prévoyance" => prevoyance }.select { |_, amount| amount.to_f.positive? }
  end

  # At most one of the two risks carries ARR.
  def single_risk?
    risks.size <= 1
  end

  def threshold
    single_risk? ? MIN_SINGLE_RISK : MIN
  end

  def below_threshold?
    estimated? && total < threshold
  end
end
