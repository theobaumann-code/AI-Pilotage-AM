# Overlay the current BO state on the BI snapshot. Never write live letters into the BI table: the next
# BI import can lag behind the BO. A failed or partial read preserves the entire snapshot, with a warning.
# Every letter created in 2026 is followed whatever its status, so a signed or canceled one stays with its new
# status. Rows are [termination, account] pairs, as BiPendingTermination.with_accounts returns them.
class PendingTerminationsLive
  Result = Struct.new(:rows, :read_at, :error, :connected, :live_window, keyword_init: true)
  PRODUCTS = { "other" => 0, "health_mutual" => 1, "provident_insurance" => 2, "health_and_provident" => 3,
    "tns_health_mutual" => 4, "tns_provident_insurance" => 5, "civil_liability" => 6 }.freeze
  COLLEGES = { "cadre" => "Cadres", "no_cadre" => "Non Cadres", "all_staff" => "Ensemble du personnel" }.freeze
  COLLEGE_TYPES = { "cadre" => 1, "no_cadre" => 2, "all_staff" => 3 }.freeze
  STATUSES = BiPendingTermination::STATUS_CODES.invert.freeze
  FOLLOWED_FROM = Date.new(2026, 1, 1)

  def initialize(client: nil, context_client: nil, cache: Rails.cache)
    @client = client
    @context_client = context_client
    @cache = cache
  end

  def read(force: false)
    baseline = BiPendingTermination.all.to_a
    connection = SidecareMcpConnection.current
    return Result.new(rows: with_accounts(baseline), connected: false) unless connection || @client

    settings = AppSetting.instance
    imported = settings.pending_terminations_imported_through
    raise SidecareMcpClient::Error, "Synchronisez la BI pour initialiser la vision en direct." unless imported
    scope = [ connection&.id, connection&.updated_at&.to_f, settings.pending_terminations_synced_at&.to_f, imported.iso8601 ]
    key = [ "pending-terminations-live-v3", *scope, today.iso8601 ]
    # The last successful read: kept outside the BO window and during a pause, until the next BI import.
    last_key = [ "pending-terminations-live-last-v1", *scope ]
    window = SidecareMcpClient.live_window?
    @cache.delete(key) if force
    live = @cache.read(key)
    unless live
      # Outside the window, only a manual refresh reads the BO.
      return overlay(baseline, @cache.read(last_key), window: false) unless window || force

      begin
        letters = (@client || SidecareMcpClient.new(connection: connection)).terminations(from: [ imported, today ].min, through: today)
        validate!(letters)
        live = { letters: letters, context: context(letters.select { |letter| followed?(letter) }), read_at: Time.current }
        @cache.write(key, live, expires_in: SidecareMcpClient::READ_EVERY)
        @cache.write(last_key, live, expires_in: 4.days)
      rescue SidecareMcpClient::Error, BigQueryClient::QueryError => error
        last = @cache.read(last_key)
        return last ? overlay(baseline, last, window: window, error: error.message) :
          Result.new(rows: with_accounts(baseline), error: error.message, connected: true, live_window: window)
      end
    end
    overlay(baseline, live, window: window)
  rescue SidecareMcpClient::Error, BigQueryClient::QueryError => error
    Result.new(rows: with_accounts(baseline), error: error.message, connected: true)
  end

  private

  def overlay(baseline, live, window:, error: nil)
    return Result.new(rows: with_accounts(baseline), connected: true, live_window: window, error: error) unless live

    changed = live[:letters].map { |letter| letter.fetch("id") }
    indexed = baseline.index_by(&:bi_id)
    rows = baseline.reject { |termination| changed.include?(termination.bi_id) }
    live[:letters].select { |letter| followed?(letter) }.each do |letter|
      old = indexed[letter["id"]]
      facts = live[:context][letter["id"]]
      raise SidecareMcpClient::Error, "Rattachement BI incomplet pour les résiliations en direct." unless facts
      product = PRODUCTS[letter["product_type"]]
      contract = letter["terminable"] || {}
      name = old&.name.presence || [ BiPendingTermination::PRODUCTS[product], letter["organization_name"], COLLEGES[letter["college_type"]] ].compact.join(" - ")
      rows << BiPendingTermination.new(bi_id: letter["id"], name: name, terminable_type: contract["type"],
        terminable_id: contract["contract_id"], product_type: product, college_type: COLLEGE_TYPES.fetch(letter["college_type"], 0),
        operation_status: STATUSES[letter["operation_status"]], user_pro_id: letter.dig("company", "id"),
        social_name: letter.dig("company", "social_name"), created_on: Time.iso8601(letter["created_at"]).in_time_zone("Europe/Paris").to_date,
        termination_date: letter["termination_date"], account_kind: facts["account_kind"], account_bi_id: facts["account_bi_id"],
        contract_arr: facts["contract_arr"], synced_at: live[:read_at])
    end
    Result.new(rows: with_accounts(rows), read_at: live[:read_at], connected: true, live_window: window, error: error)
  end

  def today
    Time.current.in_time_zone("Europe/Paris").to_date
  end

  def with_accounts(terminations)
    BiPendingTermination.with_accounts(terminations)
  end

  def followed?(letter)
    Time.iso8601(letter["created_at"]).in_time_zone("Europe/Paris").to_date >= FOLLOWED_FROM
  end

  def validate!(letters)
    seen = {}
    letters.each do |letter|
      unless letter.is_a?(Hash) && positive?(letter["id"]) && letter["company"].is_a?(Hash) && positive?(letter.dig("company", "id")) &&
          letter.dig("company", "social_name").is_a?(String) && SidecareMcpClient::STATUSES.include?(letter["operation_status"]) &&
          (letter["product_type"].nil? || PRODUCTS.key?(letter["product_type"])) && !seen[letter["id"]]
        raise SidecareMcpClient::Error, "Résiliation MCP invalide ou dupliquée."
      end
      seen[letter["id"]] = true
      contract = letter["terminable"]
      if contract && !(contract.is_a?(Hash) && %w[InternalContract ExternalContract].include?(contract["type"]) && positive?(contract["contract_id"]))
        raise SidecareMcpClient::Error, "Contrat de résiliation MCP invalide."
      end
      Time.iso8601(letter.fetch("updated_at"))
      Time.iso8601(letter.fetch("created_at"))
      Date.iso8601(letter["termination_date"]) if letter["termination_date"]
    end
  rescue ArgumentError, TypeError, KeyError
    raise SidecareMcpClient::Error, "Dates de résiliation MCP invalides."
  end

  def positive?(value)
    value.is_a?(Integer) && value.positive?
  end

  # Only validated integers are interpolated. A new BO letter can be joined before its BI import, including
  # company-set membership and the same Q1 net ARR as BiPendingTerminationSync.
  def context(letters)
    return {} if letters.empty?

    inputs = letters.map do |letter|
      contract = letter["terminable"] || {}
      "SELECT #{letter['id']} AS id, #{letter.dig('company', 'id')} AS user_pro_id, #{contract['contract_id'] || 0} AS contract_id, " \
        "#{contract['type'] == 'InternalContract' ? 'TRUE' : 'FALSE'} AS internal, #{PRODUCTS[letter['product_type']] || 0} AS product_type"
    end.join(" UNION ALL ")
    sql = format(File.read(Rails.root.join("app/services/pending_terminations_context_query.sql")),
      dataset: "`#{ENV.fetch('BI_BIGQUERY_PROJECT_ID', 'dogwood-method-256009')}.#{ENV.fetch('BI_BIGQUERY_DATASET', 'BI_EU')}`",
      inputs: inputs, health_tsa_rate: BiPortfolioSync::HEALTH_TSA_RATE)
    client = @context_client || BigQueryClient.new(credentials_json: ENV["BI_BIGQUERY_CREDENTIALS_JSON"],
      project_id: ENV.fetch("BI_BIGQUERY_PROJECT_ID", "dogwood-method-256009"), location: ENV.fetch("BI_BIGQUERY_LOCATION", "EU"))
    client.query(sql).index_by { |row| row["id"] }
  end
end
