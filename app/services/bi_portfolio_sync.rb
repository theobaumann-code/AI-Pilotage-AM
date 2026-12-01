# Pulls the BI's view of every account (company set, or user pro outside any set) - its "responsable AM" in the
# BO and its CSM, its ARR and the risks it is covered for - into bi_accounts, which "Attribution portefeuille" reads for the
# next campaign. A full replace each run: an account reassigned in the BO shows up under its new AM on the next
# sync, one that lost its AM drops into "Comptes sans AM". The query itself lives in bi_portfolio_query.sql and
# returns one row per account and contract - those of a client signed but not yet taken up by the ops included, counted
# apart (onboarding_contracts_count) - and the BO user pros each account is made of (user_pro_ids); the ARR of a
# contract is its invoicing of the reference quarter when it was signed before June 1st of that year (contract_reference in the query), otherwise what the Analytics engine
# (AnalyticsArr) chooses.
class BiPortfolioSync
  QUERY_PATH = Rails.root.join("app/services/bi_portfolio_query.sql")
  # TSA on health premiums, removed so that health ARR is net - the 2026 rate, the same as the upsell formula. Health
  # premiums, invoiced as well as estimated, include it; provident carries none.
  HEALTH_TSA_RATE = UpsellDeal::MUTUELLE_TAXE
  ACCOUNT_COLUMNS = %w[kind name siren user_pros_count am_email am_name csm_email csm_name employees_count].freeze

  def self.sync!
    new.sync!
  end

  def initialize(client: nil, dataset: ENV.fetch("BI_BIGQUERY_DATASET", "BI_EU"))
    @client = client
    @dataset = dataset
  end

  # Returns the number of accounts written. Raises BigQueryClient::QueryError (nothing replaced) if BigQuery
  # can't be reached or answers with nothing at all - an empty answer is far likelier a broken query or
  # permission than a company with no client left, and must not wipe the page.
  def sync!
    rows = client.query(sql)
    raise BigQueryClient::QueryError, "BigQuery n'a renvoyé aucun compte" if rows.empty?

    now = Time.current
    today = Time.find_zone("Europe/Paris").today.iso8601
    @forced = BiArrOverride.keys
    records = rows.group_by { |row| [ row["kind"], row["account_id"] ] }.map { |_, account_rows| record_for(account_rows, now, today) }
    BiAccount.transaction do
      BiAccount.delete_all
      BiAccount.insert_all!(records)
    end
    records.size
  end

  def sql
    dataset = "`#{project_id}.#{@dataset}`"
    quarter = reference_quarter
    format(File.read(QUERY_PATH), dataset: dataset, year: quarter[:year], quarter_start: quarter[:start].iso8601,
           quarter_end: quarter[:end].iso8601, arr_estimate_ctes: BiArrEstimateSql.ctes(dataset, year: quarter[:year]))
  end

  # The last quarter whose invoicing is reliable: Q3 of last year until March, its Q4 in April and May, Q1 of the year
  # from June on. The engine reads the invoices of that same year.
  def reference_quarter
    today = Time.find_zone("Europe/Paris").today
    year, number = case today.month
    when 1..3 then [ today.year - 1, 3 ]
    when 4, 5 then [ today.year - 1, 4 ]
    else [ today.year, 1 ]
    end
    start = Date.new(year, number * 3 - 2, 1)
    { year: year, label: "T#{number} #{year}", start: start, end: start.end_of_quarter }
  end

  private

  def client
    @client ||= BigQueryClient.new(credentials_json: ENV["BI_BIGQUERY_CREDENTIALS_JSON"], project_id: project_id,
      location: ENV.fetch("BI_BIGQUERY_LOCATION", "EU"))
  end

  def project_id
    ENV.fetch("BI_BIGQUERY_PROJECT_ID", "dogwood-method-256009")
  end

  def record_for(rows, now, today)
    first = rows.first
    attrs = first.slice(*ACCOUNT_COLUMNS).symbolize_keys
    %w[am csm].each do |suivi|
      attrs[:"#{suivi}_email"] = attrs[:"#{suivi}_email"].to_s.strip.downcase.presence
      attrs[:"#{suivi}_name"] = attrs[:"#{suivi}_name"].to_s.strip.presence
    end

    # BI joins can repeat an identical contract row. Count it once without collapsing different estimates.
    contracts = rows.select { |row| row["account_contract_id"] }.uniq
    results = contracts.map do |row|
      result = row["contract_id"] ? reference_contract(row) || AnalyticsArr.contract(row, today: today) : unknown_contract(row)
      invoiced = invoiced_contract(row, result)
      [ net_of_tsa(result, row), invoiced && net_of_tsa(invoiced, row) ]
    end
    referenced = results.filter_map { |result, _| result[:risque] if result[:basis] == "reference" }
    valued = results.zip(contracts).reject { |(result, _), row| covered?(result, row, referenced, today) }.map(&:first)
    covered = results.size - valued.size
    engine = arr_attrs(valued.map(&:first), covered)
    # The real invoicing wherever an estimated contract has one: what an admin can force instead (BiArrOverride).
    invoice = arr_attrs(valued.map { |result, invoiced| invoiced || result }, covered) if valued.any?(&:last)
    forced = !invoice.nil? && @forced.include?([ first["kind"], first["account_id"] ])
    contract_results = results.map(&:first)

    attrs.merge(forced ? invoice : engine).merge(
      bi_id: first["account_id"],
      contracts_count: results.size,
      onboarding_contracts_count: contracts.count { |row| row["onboarding"] },
      user_pro_ids: first["user_pro_ids"].to_s.split(",").map(&:to_i),
      has_sante: contract_results.any? { |r| r[:risque] == "sante" },
      has_prevoyance: contract_results.any? { |r| r[:risque] == "prevoyance" },
      has_standard_sante: contract_results.any? { |r| r[:risque] == "sante" && r[:standard] },
      has_sur_mesure_sante: contract_results.any? { |r| r[:risque] == "sante" && !r[:standard] },
      arr_variants: invoice && { "engine" => engine, "invoice" => invoice }.as_json,
      arr_forced: forced,
      synced_at: now, created_at: now, updated_at: now
    )
  end

  def net_of_tsa(result, row)
    net = row["risque"] == "sante" ? 1 + HEALTH_TSA_RATE : 1
    result.merge(arr: result[:arr].to_f / net, risque: row["risque"], standard: row["standard"])
  end

  # A contract in force with no visible employee, beside a contract of the same risk valued at the reference quarter:
  # its employees are billed on that one (a group billed on its head company), so it adds no ARR of its own.
  def covered?(result, row, referenced, today)
    row["contract_id"].present? && result[:basis] != "reference" && referenced.include?(result[:risque]) &&
      row["visible_employees"].to_i.zero? && row["start_date"].to_s <= today
  end

  # The BiAccount::ARR_COLUMNS of a set of contract results; `covered` contracts are left out of it (covered?).
  def arr_attrs(results, covered = 0)
    arr_of = ->(list) { list.sum { |r| r[:arr] }.round(2) }
    calculation = AnalyticsArr.account_calculation(results).merge("reference_quarter" => reference_quarter[:label],
      "reference_contracts" => results.count { |r| r[:basis] == "reference" }, "covered_contracts" => covered) if results.any?
    {
      arr: arr_of.call(results),
      arr_sante: arr_of.call(results.select { |r| r[:risque] == "sante" }),
      arr_prevoyance: arr_of.call(results.select { |r| r[:risque] == "prevoyance" }),
      arr_billed: arr_of.call(results.select { |r| r[:source] == "invoice" }),
      arr_estimated: arr_of.call(results.reject { |r| r[:source] == "invoice" }),
      contracts_estimated: results.count { |r| r[:source] != "invoice" },
      arr_source: calculation&.dig("source"),
      arr_calculation: calculation
    }
  end

  # A contract signed before June 1st of the reference year, valued at that quarter's invoicing annualised. Nil for any
  # other: the engine decides.
  def reference_contract(row)
    return unless row["reference_arr"]

    quarter = reference_quarter
    AnalyticsArr.result(AnalyticsArr.normalize(row), arr: row["reference_arr"].to_f, primes: row["reference_primes"].to_f, source: "invoice",
                        source_detail: "invoice", basis: "reference", confidence: "very_high", pricing_sample_size: 0, pricing_reference_groups: 0,
                        pricing_reference: "Facturation du #{quarter[:label]} annualisée, contrat signé avant le 1er juin #{quarter[:year]}.",
                        population_projections: [])
  end

  # An estimated contract valued at its last complete invoiced period, annualised, as the engine does when the
  # invoice is representative. Nil when the engine already kept the invoice, or when there is none.
  def invoiced_contract(row, result)
    return if result[:source] == "invoice" || !row["contract_id"]

    c = AnalyticsArr.normalize(row)
    basis = AnalyticsArr.invoice_basis(c)
    return unless basis

    result.merge(arr: basis[:arr], primes: basis[:primes], source: "invoice", source_detail: "invoice", confidence: "very_high",
                 pricing_reference: "Facturation réelle forcée à la place de l'estimation. " \
                                    "#{c[:invoice_reference] || "Dernière période facturée complète, annualisée."}",
                 pricing_sample_size: c[:invoice_affiliates], pricing_reference_groups: 0, population_projections: [])
  end

  # An account contract the engine doesn't see: nothing to value it with.
  def unknown_contract(row)
    { contract_id: row["account_contract_id"], arr: nil, source: "estimation", source_detail: "none", confidence: "very_low",
      pricing_reference: nil, pricing_sample_size: 0, pricing_reference_groups: 0, months_invoiced: 0, population_projections: [] }
  end
end
