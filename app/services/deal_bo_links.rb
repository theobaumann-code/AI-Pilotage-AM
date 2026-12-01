require "digest"

# The BO records (user pros) of HubSpot deals, read from the BI by the same links as "KAM Éligible" (Analytics'
# getKamDealUserProIds, src/lib/bq/kam-accounts.ts): the deal's "ID du prospect BO", the quotes asked for the deal, and
# the deal's HubSpot company - its own BO id ("hoggo_id"), the user pros carrying its HubSpot id, and those of the
# same SIRET. ArrEtPrimes.group_arr then reads their groups' ARR.
# When none of these finds anything, read_by_name is a last resort, for the subscriptions only (BoSubscriptions): the
# BO clients (an active internal contract) whose group or company name is exactly the deal's HubSpot company name.
class DealBoLinks
  CACHE_TTL = 1.hour

  def initialize(client: nil, dataset: ENV.fetch("BI_BIGQUERY_DATASET", "BI_EU"), cache: Rails.cache)
    @client = client
    @dataset = dataset
    @cache = cache
  end

  # { HubSpot deal id => [user pro id, ...] }, only the deals with at least one.
  def read(deal_ids)
    ids = Array(deal_ids).map(&:to_s).grep(/\A\d+\z/).uniq.sort
    return {} if ids.empty?

    rows = @cache.fetch([ "deal-bo-links-v1", Digest::SHA256.hexdigest(ids.join(",")) ], expires_in: CACHE_TTL) do
      client.query(sql(ids))
    end
    rows.group_by { |row| row["deal_id"].to_s }.transform_values { |found| found.map { |row| row["user_pro_id"].to_i }.uniq.sort }
    end

  # { HubSpot deal id => [user pro id, ...] }, by name (see above): only the deals whose name leads to a single BO group,
  # never a partial match ("Raise" finds the group "RAISE", not "iRaiser" nor "Dataraise").
  def read_by_name(deal_ids)
    ids = Array(deal_ids).map(&:to_s).grep(/\A\d+\z/).uniq.sort
    return {} if ids.empty?

    rows = @cache.fetch([ "deal-bo-name-links-v1", Digest::SHA256.hexdigest(ids.join(",")) ], expires_in: CACHE_TTL) do
      client.query(name_sql(ids))
    end
    rows.group_by { |row| row["deal_id"].to_s }.transform_values { |found| found.map { |row| row["user_pro_id"].to_i }.uniq.sort }
  end

  def sql(deal_ids)
    dataset = "`#{project_id}.#{@dataset}`"
    list = "[#{deal_ids.map { |id| "'#{id}'" }.join(", ")}]"
    <<~SQL
      WITH #{deals_cte(dataset, list)},
        c AS (
          SELECT CAST(id AS STRING) AS company_id, SAFE_CAST(properties_hoggo_id AS INT64) AS bo_id,
            REGEXP_REPLACE(IFNULL(properties_siret, ''), r'\\D', '') AS siret
          FROM #{dataset}.hs_companies
          WHERE CAST(id AS STRING) IN (SELECT company_id FROM d)
          QUALIFY ROW_NUMBER() OVER (PARTITION BY id ORDER BY updatedAt DESC) = 1
        ),
        u AS (
          SELECT id, CAST(hubspot_id AS STRING) AS company_id, REGEXP_REPLACE(IFNULL(CAST(siret AS STRING), ''), r'\\D', '') AS siret
          FROM #{dataset}.user_pros
          QUALIFY ROW_NUMBER() OVER (PARTITION BY id ORDER BY updated_at DESC) = 1
        )
        SELECT DISTINCT deal_id, user_pro_id FROM (
          SELECT deal_id, bo_id AS user_pro_id FROM d
          UNION ALL SELECT d.deal_id, c.bo_id FROM d JOIN c USING (company_id)
          UNION ALL SELECT CAST(q.hubspot_id AS STRING), q.user_pro_id FROM #{dataset}.quotation_demands q
            WHERE CAST(q.hubspot_id AS STRING) IN UNNEST(#{list})
          UNION ALL SELECT d.deal_id, u.id FROM d JOIN u USING (company_id)
          UNION ALL SELECT d.deal_id, u.id FROM d JOIN c USING (company_id) JOIN u ON LENGTH(c.siret) = 14 AND u.siret = c.siret
        )
        WHERE user_pro_id > 1
      SQL
    end

  # Names compared without case, accents, spaces nor punctuation; at least 3 characters left.
  def name_sql(deal_ids)
    dataset = "`#{project_id}.#{@dataset}`"
    list = "[#{deal_ids.map { |id| "'#{id}'" }.join(", ")}]"
    norm = ->(column) { "REGEXP_REPLACE(LOWER(NORMALIZE(IFNULL(#{column}, ''), NFD)), r'[^a-z0-9]', '')" }
    <<~SQL
      WITH #{deals_cte(dataset, list)},
      c AS (
        SELECT CAST(id AS STRING) AS company_id, #{norm.call("properties_name")} AS name
        FROM #{dataset}.hs_companies
        WHERE CAST(id AS STRING) IN (SELECT company_id FROM d)
        QUALIFY ROW_NUMBER() OVER (PARTITION BY id ORDER BY updatedAt DESC) = 1
      ),
      clients AS (
        SELECT DISTINCT user_pro_id FROM (
          SELECT user_pro_id, contract_status FROM #{dataset}.internal_contracts
          QUALIFY ROW_NUMBER() OVER (PARTITION BY id ORDER BY updated_at DESC) = 1
        ) WHERE contract_status = 'Actif'
      ),
      u AS (
        SELECT id, #{norm.call("group_name")} AS group_key, #{norm.call("social_name")} AS social_key
        FROM #{dataset}.user_pros
        WHERE id IN (SELECT user_pro_id FROM clients)
        QUALIFY ROW_NUMBER() OVER (PARTITION BY id ORDER BY updated_at DESC) = 1
      ),
      m AS (
        SELECT d.deal_id, u.id AS user_pro_id, u.group_key
        FROM d JOIN c USING (company_id)
        JOIN u ON LENGTH(c.name) >= 3 AND (u.group_key = c.name OR u.social_key = c.name)
      )
      SELECT DISTINCT deal_id, user_pro_id FROM m
      WHERE deal_id IN (SELECT deal_id FROM m GROUP BY deal_id HAVING COUNT(DISTINCT group_key) = 1)
    SQL
  end

  private

  # The deals asked for: their "ID du prospect BO" and their HubSpot company (the only one, or the primary).
  def deals_cte(dataset, list)
    <<~SQL.chomp
      d AS (
        SELECT CAST(id AS STRING) AS deal_id, SAFE_CAST(properties_id_du_prospect_bo AS INT64) AS bo_id,
          IF(ARRAY_LENGTH(JSON_VALUE_ARRAY(TO_JSON_STRING(companies))) = 1,
             JSON_VALUE_ARRAY(TO_JSON_STRING(companies))[OFFSET(0)],
             CAST(properties_hs_primary_associated_company AS STRING)) AS company_id
      FROM #{dataset}.hs_deals
      WHERE CAST(id AS STRING) IN UNNEST(#{list})
      QUALIFY ROW_NUMBER() OVER (PARTITION BY id ORDER BY updatedAt DESC, _airbyte_extracted_at DESC) = 1
    )
  SQL
end

  def client
    @client ||= BigQueryClient.new(credentials_json: ENV["BI_BIGQUERY_CREDENTIALS_JSON"], project_id: project_id,
      location: ENV.fetch("BI_BIGQUERY_LOCATION", "EU"))
  end

  def project_id
    ENV.fetch("BI_BIGQUERY_PROJECT_ID", "dogwood-method-256009")
  end
end
