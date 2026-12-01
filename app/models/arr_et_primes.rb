# "ARR et primes > Détail par deal" of SideCare Analytics, rebuilt from its own rollup (AnalyticsClient#arr_stats) so the
# figures are Analytics' to the euro: one row per deal signed in the year, per sales, with its signed and visible
# employees, retained premiums and ARR, commission rate, invoiced premiums and ARR, and the source of the ARR.
#
# Ported from, in Analytics: StatsTab.tsx (deals of the sales of the selected team), sales-arr-basis.ts
# (salesArrForBasis: a deal's amounts summed from its contracts, converted to the HT or TTC basis), insurer-filters.ts
# (convertContractPremiumBasis), analytics-settings-core.ts (healthTsaRateForYear), arr-grouping.ts
# (arrCompanyGroupKey), arr-detail-filters.ts (numeric filters, displayed units) and arr-source-label.ts
# (isArrUnestimable, arrConfidenceShares, arrSourceSummary).
#
# Added here: each contract's date d'effet (ArrDealContext), by which the deals can be narrowed - a deal then keeps only
# the contracts that take effect in the range, as Analytics narrows them by insurer - and the deal's "Responsable AM".
class ArrEtPrimes
  FIRST_YEAR = 2021
  BASES = %w[HT TTC].freeze
  DEFAULT_HEALTH_TSA_RATE = 0.1532
  HEALTH_TSA_RATE_BEFORE_2026 = 0.1327
  HEALTH_TSA_RATE_CHANGE_YEAR = 2026
  CONFIDENCE_ORDER = AnalyticsArr::CONFIDENCE_ORDER
  CONFIDENCE_LABELS = AnalyticsArr::CONFIDENCE_LABELS
  # As Analytics' ArrDetailFilters: inclusive bounds in displayed units, the rates in percent.
  METRICS = [
    [ :affiliation_rate, "Taux d'affiliation" ], [ :visibility_rate, "Taux de visibles" ],
    [ :salaries_count, "Salariés" ], [ :visible_employees, "Visibles" ], [ :primes, "Primes %{basis} retenues" ],
    [ :arr, "ARR %{basis} retenu" ]
  ].freeze
  PERCENT_METRICS = %i[affiliation_rate visibility_rate].freeze
  # The AM filter's value for the deals nobody is Responsable AM of.
  NO_AM = "Sans AM".freeze
  RISKS = [ "Santé", "Prévoyance" ].freeze
  # "Comptes > 5 000€ ARR sans AM" on the key figures.
  BIG_ACCOUNT_ARR = 5_000
  RELIABILITY_NOTE = "Ce niveau qualifie la source du prix, pas l’effectif : tant que le recensement n’est pas complet, les affiliés " \
                     "restent projetés depuis les salariés visibles ou signés. Très élevée : prix observé sur le contrat (factures " \
                     "complètes, affiliations ou DSN propres). Élevée : tarifs du contrat, avec mix familial estimé si nécessaire ; " \
                     "premières factures projetées ; masses DSN du groupe aux taux du contrat. Moyenne : prix de contrats de même CCN " \
                     "et collège, ou affiliations du contrat sur un petit échantillon. Faible : références plus larges (collège, " \
                     "portefeuille) ou taux DSN d’un autre contrat. Pour un deal ou un total, le niveau affiché est celui de la " \
                     "majorité de l’ARR, comme dans le pipe.".freeze
  BO_BASE = "https://www.sidecare.com/administration".freeze

  Deal = Struct.new(:group_id, :group_type, :group_name, :social_name, :sales_name, :contract_type, :types, :banking_actor,
                    :salaries_count, :visible_employees, :primes, :commission_rate, :arr, :factured_primes, :factured_arr,
                    :source, :source_details, :confidence, :confidence_shares, :pricing_references, :population_projections,
                    :pricing_sample_size, :pricing_reference_groups, :formula_versions, :calculated_at, :signature_date,
                    :date_effet, :am_names, :affiliation, keyword_init: true) do
    def name
      group_name.presence || social_name
    end

    # Affiliés / visibles, of one risk ("Santé", "Prévoyance") or of all; nil without a visible employee to divide by.
    # affiliation: { risk => [affiliates, visibles] }, summed over the deal's collective contracts.
    def affiliation_rate(risk = nil)
      pairs = risk ? [ affiliation.to_h[risk] ].compact : affiliation.to_h.values
      visibles = pairs.sum(&:last)
      visibles.positive? ? pairs.sum(&:first).to_f / visibles : nil
    end

    # Salariés visibles / salariés déclarés (signed); nil without a declared employee.
    def visibility_rate
      salaries_count.positive? ? visible_employees.to_f / salaries_count : nil
    end

    def am
      am_names.join(" / ").presence
    end

    def tns?
      contract_type.to_s.include?("Tns")
    end

    # Analytics' isArrUnestimable: no price at all - premiums, ARR and rate are then shown as "-".
    def unestimable?
      source != "invoice" && source_details.any? && source_details.all? { |method| method == "none" }
    end

    def bo_url
      return "#{BO_BASE}/contrats-individuels/#{group_id}" if tns?

      group_type == "set" ? "#{BO_BASE}/company_sets/#{group_id}" : "#{BO_BASE}/user_pros/#{group_id}"
    end

    def bo_title
      return "Contrat TNS ##{group_id}" if tns?

      group_type == "set" ? "Groupe ##{group_id}" : "Entreprise ##{group_id}"
    end

    # A metric as the numeric filters and the sort read it: nil when the deal has no price.
    def metric(key)
      return nil if %i[primes arr].include?(key) && unestimable?
      return public_send(key)&.*(100) if PERCENT_METRICS.include?(key)

      public_send(key)
    end

    def compact_source
      return "Facturé" if source == "invoice"
      return "Mixte" if source == "mixed"

      unestimable? ? "Non estimable" : "Estimé"
    end

    # Analytics' sourceLabel: { label: "Est. tarifs du contrat + …", title: the methods, population and references }.
    def source_info
      @source_info ||= AnalyticsArr.source_label("source" => source, "source_details" => source_details, "confidence" => confidence,
        "pricing_sample_size" => pricing_sample_size, "pricing_references" => pricing_references,
        "pricing_reference_groups" => pricing_reference_groups, "population_projections" => population_projections)
    end

    def reliability
      CONFIDENCE_LABELS[confidence] if confidence && !unestimable?
    end

    # Analytics' arrConfidenceShares: the share of the ARR priced at each level, or the single level of the deal.
    def shares
      if confidence_shares.is_a?(Hash) && CONFIDENCE_ORDER.any? { |level| confidence_shares[level].to_f.positive? }
        return confidence_shares
      end
      return nil unless confidence

      CONFIDENCE_ORDER.index_with { |level| level == confidence ? 1.0 : 0.0 }
    end
  end

  attr_reader :year, :basis, :team, :teams, :date_from, :date_to, :deals, :health_tsa_rate

  def self.years(today = Time.find_zone("Europe/Paris").today)
    (FIRST_YEAR..today.year).to_a.reverse
  end

  # Analytics' healthTsaRateForYear: premiums of a year before 2026 are net of that year's TSA.
  def self.health_tsa_rate_for(year, configured)
    year < HEALTH_TSA_RATE_CHANGE_YEAR ? HEALTH_TSA_RATE_BEFORE_2026 : (configured || DEFAULT_HEALTH_TSA_RATE)
  end

  # payload: Analytics' admin-stats?view=arr; context: ArrDealContext#read for its contracts (nil before it is read).
  def initialize(payload, year:, basis: "HT", team: nil, date_from: nil, date_to: nil, health_tsa_rate: nil, context: nil)
    @year = year
    @basis = BASES.include?(basis) ? basis : "HT"
    @date_from = date_from
    @date_to = date_to
    @health_tsa_rate = self.class.health_tsa_rate_for(year, health_tsa_rate)
    sales = Array(payload["sales"])
    @teams = sales.filter_map { |s| s["teamGroup"].presence }.uniq.sort
    @team = @teams.include?(team) ? team : nil
    names = sales.select { |s| @team.nil? || s["teamGroup"] == @team }.map { |s| s["salesName"] }.to_set
    rollup = payload["rollup"] || {}
    @start_dates = context&.start_dates || {}
    @am_names = context&.am_names || {}
    @affiliates = context&.affiliates || {}
    contracts = Array(rollup["byContract"]).select { |c| names.include?(c["salesName"]) }
    @deals = build(Array(rollup["bySales"]).select { |s| names.include?(s["salesName"]) }, contracts)
  end

  def date_filter?
    date_from.present? || date_to.present?
  end

  # The contracts' ids and user pros, for ArrDealContext.
  def self.context_ids(payload)
    contracts = Array(payload.dig("rollup", "byContract"))
    collective = contracts.reject { |c| c["contractType"].to_s.include?("Tns") }
    { contract_ids: collective.map { |c| c["contractId"] }, user_pro_ids: collective.map { |c| c["userProId"] || c["groupId"] } }
  end

  # convertContractPremiumBasis: health premiums carry the TSA in TTC, provident ones never do.
  def self.convert(contract, basis:, health_tsa_rate:)
    health = contract["contractType"].to_s.include?("HealthMutual")
    source_basis = contract["premiumBasis"].presence || "TTC"
    multiplier = 1 + (contract["healthTsaRate"] || health_tsa_rate).to_f
    divisor = !health || source_basis == basis ? 1.0 : (basis == "HT" ? multiplier : 1 / multiplier)
    { primes: contract["primesAnnualisees"].to_f / divisor, arr: contract["arr"].to_f / divisor,
      factured_primes: contract["facturedPrimes"].to_f / divisor, factured_arr: contract["facturedArr"].to_f / divisor }
  end

  # The ARR HT this page retains for the BO groups of the given user pros, as "KAM Éligible" reads it for a signed
  # account (Analytics' kamArrFromContracts): every contract of each group holding one of them, all sales together,
  # summed per risk. A DealArr marked with the year, or nil when none of them has a contract signed in the year.
  def self.group_arr(payload, user_pro_ids, year:, health_tsa_rate:)
    ids = Array(user_pro_ids).map(&:to_i).to_set
    contracts = Array(payload.dig("rollup", "byContract"))
    groups = contracts.select { |c| c["userProId"] && ids.include?(c["userProId"].to_i) }.map { |c| [ c["groupType"], c["groupId"] ] }.to_set
    return nil if groups.empty?

    tsa = health_tsa_rate_for(year, health_tsa_rate)
    amounts = { "Santé" => 0.0, "Prévoyance" => 0.0 }
    contracts.select { |c| groups.include?([ c["groupType"], c["groupId"] ]) }.each do |c|
      risk = c["contractType"].to_s.include?("HealthMutual") ? "Santé" : "Prévoyance"
      amounts[risk] += convert(c, basis: "HT", health_tsa_rate: tsa)[:arr]
    end
    DealArr.new(total: amounts.values.sum, sante: amounts["Santé"], prevoyance: amounts["Prévoyance"], retained_year: year)
  end

  # ---------- Key figures ----------

  # The key figures above the table, for the deals shown: the accounts over BIG_ACCOUNT_ARR of retained ARR with no
  # Responsable AM (TNS contracts, individual, never have one), the accounts with one, and the affiliation rate
  # (affiliés / visibles, all deals pooled) per risk and in all.
  def self.key_figures(deals)
    collective = deals.reject(&:tns?)
    pooled = ->(risk) do
      pairs = deals.flat_map { |d| risk ? [ d.affiliation.to_h[risk] ].compact : d.affiliation.to_h.values }
      visibles = pairs.sum(&:last)
      visibles.positive? ? pairs.sum(&:first).to_f / visibles : nil
    end
    big = collective.select { |d| d.am.nil? && !d.unestimable? && d.arr > BIG_ACCOUNT_ARR }
    { big_without_am: big.size, big_without_am_arr: big.sum(&:arr), accounts: collective.size,
      with_am: collective.count { |d| d.am.present? },
      affiliation: RISKS.index_with { |risk| pooled.call(risk) }.merge("Total" => pooled.call(nil)) }
  end

  # The AM filter's choices: NO_AM, then every Responsable AM of the deals.
  def self.am_options(deals)
    [ NO_AM ] + deals.flat_map(&:am_names).uniq.sort_by { |name| search_key(name) }
  end

  # ams: names from am_options; a deal matches one of its AMs, or NO_AM when it has none.
  def self.filter_ams(deals, ams)
    return deals if ams.blank?

    deals.select { |d| d.am_names.empty? ? ams.include?(NO_AM) : d.am_names.intersect?(ams) }
  end

  # Share of the retained ARR at each reliability level, most reliable first, like the pipe landing.
  def self.reliability_breakdown(deals)
    totals = Hash.new(0.0)
    total = 0.0
    deals.each do |deal|
      shares = deal.shares
      next unless shares && deal.arr.positive?

      sum = CONFIDENCE_ORDER.sum { |level| shares[level].to_f }
      next unless sum.positive?

      CONFIDENCE_ORDER.each { |level| totals[level] += deal.arr * shares[level].to_f / sum }
      total += deal.arr
    end
    return [] unless total.positive?

    CONFIDENCE_ORDER.reverse.map { |level| [ level, totals[level] / total ] }.select { |_, share| share >= 0.0005 }
  end

  # ---------- Filters (ArrByDealTable search, arr-detail-filters.ts) ----------

  def self.search_key(value)
    I18n.transliterate(value.to_s).downcase.strip.squeeze(" ")
  end

  def self.search(deals, query)
    needle = search_key(query)
    return deals if needle.blank?

    deals.select do |d|
      [ d.group_name, d.social_name, d.sales_name, d.types.join(" "), d.contract_type, d.banking_actor, d.group_id.to_s, d.am ]
        .compact.any? { |value| search_key(value).include?(needle) }
    end
  end

  # ranges: { metric => [min, max] } (Float or nil), bounds included.
  def self.filter_metrics(deals, ranges)
    active = ranges.select { |_, (min, max)| min || max }
    return deals if active.empty?

    deals.select do |deal|
      active.all? do |key, (min, max)|
        value = deal.metric(key)
        !value.nil? && value >= (min || -Float::INFINITY) - 1e-9 && value <= (max || Float::INFINITY) + 1e-9
      end
    end
  end

  private

  def build(sales, contracts)
    totals = {}
    contracts.each do |contract|
      date = date_effet(contract)
      next if date_filter? && !in_range?(date)

      c = convert(contract)
      key = deal_key(contract["salesName"], contract)
      t = totals[key] ||= { primes: 0.0, arr: 0.0, factured_primes: 0.0, factured_arr: 0.0, contract_type: contract["contractType"].to_s,
                            types: Set.new, actors: Set.new, sources: Set.new, details: Set.new, salaries: {}, visibles: {},
                            dates: [], ams: Set.new, affiliation: {} }
      t[:primes] += c[:primes]
      t[:arr] += c[:arr]
      t[:factured_primes] += c[:factured_primes]
      t[:factured_arr] += c[:factured_arr]
      t[:types].merge(Array(contract["types"]))
      t[:actors] << (contract["bankingActor"].to_s.strip.presence || "Non renseigné")
      t[:sources] << contract["source"] if contract["source"]
      t[:details].merge(Array(contract["sourceDetails"]))
      user_pro = contract["userProId"] || contract["groupId"]
      t[:salaries][user_pro] = [ t[:salaries][user_pro].to_i, contract["salariesCount"].to_i ].max
      t[:visibles][user_pro] = [ t[:visibles][user_pro].to_i, contract["visibleEmployees"].to_i ].max
      t[:dates] << date if date
      am = @am_names[user_pro.to_i] unless contract["contractType"].to_s.include?("Tns")
      t[:ams] << am if am
      add_affiliation(t[:affiliation], contract)
    end

    sales.flat_map do |s|
      Array(s["deals"]).filter_map do |deal|
        t = totals[deal_key(s["salesName"], deal)]
        next unless t

        sources = t[:sources].to_a
        Deal.new(
          group_id: deal["groupId"], group_type: deal["groupType"], group_name: deal["groupName"], social_name: deal["socialName"].to_s,
          sales_name: s["salesName"], contract_type: t[:contract_type], types: t[:types].to_a.sort, banking_actor: t[:actors].to_a.sort.join(" / "),
          # A narrower date d'effet keeps only the employees of the contracts left, as Analytics does for an insurer.
          salaries_count: !date_filter? && !deal["salariesCount"].nil? ? deal["salariesCount"].to_i : t[:salaries].values.sum,
          visible_employees: t[:visibles].values.sum,
          primes: t[:primes], arr: t[:arr], commission_rate: t[:primes].positive? ? t[:arr] / t[:primes] : 0.0,
          factured_primes: t[:factured_primes], factured_arr: t[:factured_arr],
          source: sources.size > 1 ? "mixed" : (sources.first || deal["source"]), source_details: t[:details].to_a,
          confidence: deal["calculationConfidence"], confidence_shares: deal["confidenceShares"],
          pricing_references: Array(deal["pricingReferences"]), pricing_sample_size: deal["pricingSampleSize"].to_i,
          pricing_reference_groups: deal["pricingReferenceGroups"].to_i, formula_versions: Array(deal["formulaVersions"]),
          calculated_at: deal["calculatedAt"],
          population_projections: Array(deal["populationProjections"]).map { |p| p.is_a?(Hash) ? p.deep_transform_keys { |k| k.to_s.underscore } : p },
          signature_date: deal["proSignatureDate"], date_effet: t[:dates].min, am_names: t[:ams].to_a.sort,
          affiliation: t[:affiliation]
        )
      end
    end
  end

  # A collective contract's affiliates today (ArrDealContext) against its visible employees, under its risk. TNS
  # contracts are individual, and a contract the BI was not read for, or without a visible employee, has no rate.
  def add_affiliation(affiliation, contract)
    type = contract["contractType"].to_s
    return if type.include?("Tns")

    visibles = contract["visibleEmployees"].to_i
    affiliates = @affiliates[contract["contractId"].to_i]
    return unless visibles.positive? && affiliates

    risk = type.include?("HealthMutual") ? "Santé" : "Prévoyance"
    pair = affiliation[risk] ||= [ 0, 0 ]
    pair[0] += affiliates
    pair[1] += visibles
  end

  # A collective contract's start_date from the BI; a TNS contract's is the date Analytics keeps for it.
  def date_effet(contract)
    return contract["proSignatureDate"].presence&.first(10) if contract["contractType"].to_s.include?("Tns")

    @start_dates[contract["contractId"].to_i]&.first(10)
  end

  def in_range?(date)
    return false if date.nil?

    (date_from.nil? || date >= date_from.iso8601) && (date_to.nil? || date <= date_to.iso8601)
  end

  def convert(contract)
    self.class.convert(contract, basis: basis, health_tsa_rate: @health_tsa_rate)
  end

  def deal_key(sales_name, row)
    [ sales_name, group_key(row) ]
  end

  # arrCompanyGroupKey: every Nibelis entity is one deal, otherwise the company set or the user pro.
  def group_key(row)
    name = I18n.transliterate((row["groupName"].presence || row["socialName"]).to_s).downcase
      .gsub(/\b(groupe|group)\b/, "").gsub(/[^a-z0-9]/, "")
    return "company:nibelis" if name == "nibelis"

    "#{row["groupType"] == "set" ? "set" : "user_pro"}:#{row["groupId"]}"
  end
end
