# Pulls the CSM teams' Zendesk tickets from BigQuery into csm_ticket_events, which the "Dashboard CSM" pages read. A
# full replace each run, like BiPortfolioSync: the query (bi_csm_tickets_query.sql) rebuilds every ticket, so one
# solved, reassigned or updated since the last run shows up as it is now.
class CsmTicketStatsSync
  QUERY_PATH = Rails.root.join("app/services/bi_csm_tickets_query.sql")
  COLUMNS = %w[evenement jour ticket_id status equipe agent organisation cause_racine client_interne entrant sortant
               en_stock avis_positif avis_negatif avec_metriques reouvert nb_reponses transfert_equipe fcr
               resolution_ouvre_h premiere_reponse_ouvre_h date_creation_stock j_sans_maj_stock age_ouvres_stock].freeze
  FLAGS = %w[client_interne entrant sortant en_stock avis_positif avis_negatif avec_metriques reouvert transfert_equipe
             fcr].freeze

  def self.sync!
    new.sync!
  end

  def initialize(client: nil, dataset: ENV.fetch("BI_BIGQUERY_DATASET", "BI_EU"))
    @client = client
    @dataset = dataset
  end

  # Returns the number of rows written. Raises BigQueryClient::QueryError (nothing replaced) if BigQuery can't be
  # reached or answers with nothing at all, which must not empty the dashboard. The rows are written one BigQuery
  # result page at a time - some 260 000 of them, too many to hold in the worker's memory at once - inside a single
  # transaction, so the page keeps showing the previous import until the new one is complete.
  def sync!
    now = Time.current
    CsmTicketEvent.transaction do
      CsmTicketEvent.delete_all
      count = 0
      client.each_page(sql) { |rows| count += insert(rows, now) }
      raise BigQueryClient::QueryError, "BigQuery n'a renvoyé aucun ticket CSM" if count.zero?

      count
    end
  end

  # Writes `rows` (Hashes keyed by the query's column names) in place of every existing row.
  def replace!(rows)
    now = Time.current
    CsmTicketEvent.transaction do
      CsmTicketEvent.delete_all
      insert(rows, now)
    end
  end

  def sql
    format(File.read(QUERY_PATH), dataset: "`#{project_id}.#{@dataset}`")
  end

  private

  # Inserts `rows` and returns how many. A missing flag is false and a missing reply count zero.
  def insert(rows, now)
    records = rows.map do |row|
      COLUMNS.index_with do |column|
        value = row[column]
        if FLAGS.include?(column) then value == true || value.to_s == "true"
        elsif column == "nb_reponses" then value.to_i
        else value
        end
      end.merge("synced_at" => now)
    end
    records.each_slice(5_000) { |slice| CsmTicketEvent.insert_all!(slice) }
    records.size
  end

  def client
    @client ||= BigQueryClient.new(credentials_json: ENV["BI_BIGQUERY_CREDENTIALS_JSON"], project_id: project_id,
      location: ENV.fetch("BI_BIGQUERY_LOCATION", "EU"))
  end

  def project_id
    ENV.fetch("BI_BIGQUERY_PROJECT_ID", "dogwood-method-256009")
  end
end
