require "digest"

# What Analytics' "ARR et primes" rollup does not carry and "ARR et primes" here adds to it, read from the BI:
#   - the date d'effet (start_date) of each collective contract;
#   - the "Responsable AM" of each user pro's account, resolved as BiPortfolioSync does (bi_portfolio_query.sql): the
#     company set's own responsable AM when the user pro sits in a set, otherwise the user pro's AM;
#   - the employees affiliated today to each collective contract (health: validated affiliations, as BiArrEstimateSql
#     counts them; provident: affiliation_status 5), for the "Taux d'affiliation" (affiliés / visibles).
# TNS contracts are individual: their date d'effet is already the deal's date in Analytics, and they have no AM.
class ArrDealContext
  Result = Struct.new(:start_dates, :am_names, :affiliates, keyword_init: true)
  TODAY = "CURRENT_DATE('Europe/Paris')".freeze
  CACHE_TTL = 1.hour

  def initialize(client: nil, dataset: ENV.fetch("BI_BIGQUERY_DATASET", "BI_EU"), cache: Rails.cache)
    @client = client
    @dataset = dataset
    @cache = cache
  end

  # contract_ids: collective contract ids; user_pro_ids: the user pros behind the deals.
  def read(contract_ids:, user_pro_ids:)
    contract_ids = ids(contract_ids)
    user_pro_ids = ids(user_pro_ids)
    return Result.new(start_dates: {}, am_names: {}, affiliates: {}) if contract_ids.empty? && user_pro_ids.empty?

    key = [ "arr-deal-context-v2", Digest::SHA256.hexdigest([ contract_ids, user_pro_ids ].to_json) ]
    rows = @cache.fetch(key, expires_in: CACHE_TTL) { client.query(sql(contract_ids, user_pro_ids)) }
    start_dates = {}
    am_names = {}
    affiliates = {}
    rows.each do |row|
      if row["kind"] == "contract"
        start_dates[row["id"].to_i] = row["start_date"].presence
        affiliates[row["id"].to_i] = row["affiliates"].to_i
      else
        am_names[row["id"].to_i] = row["am_name"].presence
      end
    end
    Result.new(start_dates: start_dates, am_names: am_names, affiliates: affiliates)
  end

  def sql(contract_ids, user_pro_ids)
    dataset = "`#{project_id}.#{@dataset}`"
    <<~SQL
      WITH
      user_pros AS (
        SELECT id, account_manager_administrator_id AS am_id
        FROM #{dataset}.s_user_pros
        QUALIFY ROW_NUMBER() OVER (PARTITION BY id ORDER BY _PARTITIONTIME DESC) = 1
      ),
      administrators AS (
        SELECT id, TRIM(CONCAT(IFNULL(first_name, ''), ' ', IFNULL(last_name, ''))) AS name
        FROM #{dataset}.s_administrators
        QUALIFY ROW_NUMBER() OVER (PARTITION BY id ORDER BY _PARTITIONTIME DESC) = 1
      ),
      memberships AS (
        SELECT user_pro_id, company_set_id
        FROM #{dataset}.s_company_setings
        QUALIFY ROW_NUMBER() OVER (PARTITION BY user_pro_id ORDER BY created_at DESC, id DESC) = 1
      ),
      members AS (
        SELECT up.id AS user_pro_id, up.am_id, IF(m.company_set_id IS NULL, 'user_pro', 'set') AS kind,
               IFNULL(m.company_set_id, up.id) AS account_id
        FROM user_pros up
        LEFT JOIN memberships m ON m.user_pro_id = up.id
      ),
      set_am AS (
        SELECT g.group_id AS account_id, ANY_VALUE(mb.am_id) AS am_id
        FROM #{dataset}.groups_bo g
        JOIN members mb ON mb.kind = 'set' AND mb.account_id = g.group_id
        JOIN administrators a ON a.id = mb.am_id AND a.name = TRIM(g.account_manager)
        WHERE g.group_type = 'set'
        GROUP BY 1
      ),
      contracts AS (
        SELECT ic.id, ic.start_date
        FROM #{dataset}.internal_contracts ic
        WHERE ic.id IN UNNEST(#{list(contract_ids)})
        QUALIFY ROW_NUMBER() OVER (PARTITION BY ic.id ORDER BY ic.updated_at DESC) = 1
      ),
      contract_affiliates AS (
        SELECT h.internal_contract_id AS contract_id, COUNT(DISTINCT h.employee_id) AS affiliates
        FROM #{dataset}.health_mutual_affiliations h
        WHERE h.internal_contract_id IN UNNEST(#{list(contract_ids)})
          AND h.ins_first_validated_date IS NOT NULL AND h.employee_id IS NOT NULL
          AND COALESCE(h.start_date, h.affil_start_date, h.ins_first_validated_date) <= #{TODAY}
          AND (COALESCE(h.end_date, h.affil_end_date) IS NULL OR COALESCE(h.end_date, h.affil_end_date) >= #{TODAY})
        GROUP BY 1
        UNION ALL
        SELECT p.internal_contract_id AS contract_id, COUNT(DISTINCT p.employee_id) AS affiliates
        FROM #{dataset}.provident_insurance_affiliations p
        WHERE p.internal_contract_id IN UNNEST(#{list(contract_ids)})
          AND p.affiliation_status = 5 AND p.employee_id IS NOT NULL
          AND COALESCE(p.calc_start_date, p.start_date, p.entry_date) <= #{TODAY}
          AND (COALESCE(p.calc_end_date, p.end_date) IS NULL OR COALESCE(p.calc_end_date, p.end_date) >= #{TODAY})
        GROUP BY 1
      )
      SELECT 'user_pro' AS kind, mb.user_pro_id AS id, a.name AS am_name, CAST(NULL AS STRING) AS start_date,
             CAST(NULL AS INT64) AS affiliates
      FROM members mb
      LEFT JOIN set_am s ON mb.kind = 'set' AND s.account_id = mb.account_id
      LEFT JOIN administrators a ON a.id = IF(mb.kind = 'set', s.am_id, mb.am_id)
      WHERE mb.user_pro_id IN UNNEST(#{list(user_pro_ids)})
      UNION ALL
      SELECT 'contract' AS kind, c.id, CAST(NULL AS STRING) AS am_name, CAST(c.start_date AS STRING) AS start_date,
             IFNULL(af.affiliates, 0) AS affiliates
      FROM contracts c
      LEFT JOIN (SELECT ca.contract_id, SUM(ca.affiliates) AS affiliates FROM contract_affiliates ca GROUP BY 1) af ON af.contract_id = c.id
    SQL
  end

  private

  def ids(values)
    Array(values).filter_map { |value| Integer(value, exception: false) }.select(&:positive?).uniq.sort
  end

  def list(values)
    "ARRAY<INT64>[#{values.join(", ")}]"
  end

  def client
    @client ||= BigQueryClient.new(credentials_json: ENV["BI_BIGQUERY_CREDENTIALS_JSON"], project_id: project_id,
      location: ENV.fetch("BI_BIGQUERY_LOCATION", "EU"))
  end

  def project_id
    ENV.fetch("BI_BIGQUERY_PROJECT_ID", "dogwood-method-256009")
  end
end
