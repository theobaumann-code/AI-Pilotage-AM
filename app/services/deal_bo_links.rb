require "digest"

# The BO records (user pros) of HubSpot deals, read from the BI by the same links as "KAM Éligible" (Analytics'
# getKamDealUserProIds, src/lib/bq/kam-accounts.ts): the deal's "ID du prospect BO", the quotes asked for the deal, and
# the deal's HubSpot company - its own BO id ("hoggo_id"), the user pros carrying its HubSpot id, and those of the
# same SIRET. ArrEtPrimes.group_arr then reads their groups' ARR.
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

  def sql(deal_ids)
    dataset = "`#{project_id}.#{@dataset}`"
    list = "[#{deal_ids.map { |id| "'#{id}'" }.join(", ")}]"
    <<~SQL
      WITH d AS (
        SELECT CAST(id AS STRING) AS deal_id, SAFE_CAST(properties_id_du_prospect_bo AS INT64) AS bo_id,
          IF(ARRAY_LENGTH(JSON_VALUE_ARRAY(TO_JSON_STRING(companies))) = 1,
             JSON_VALUE_ARRAY(TO_JSON_STRING(companies))[OFFSET(0)],
             CAST(properties_hs_primary_associated_company AS STRING)) AS company_id
        FROM #{dataset}.hs_deals
        WHERE CAST(id AS STRING) IN UNNEST(#{list})
        QUALIFY ROW_NUMBER() OVER (PARTITION BY id ORDER BY updatedAt DESC, _airbyte_extracted_at DESC) = 1
      ),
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

  private

  def client
    @client ||= BigQueryClient.new(credentials_json: ENV["BI_BIGQUERY_CREDENTIALS_JSON"], project_id: project_id,
      location: ENV.fetch("BI_BIGQUERY_LOCATION", "EU"))
  end

  def project_id
    ENV.fetch("BI_BIGQUERY_PROJECT_ID", "dogwood-method-256009")
  end
end
