require "net/http"
require "json"

# The BO exposes a stateless Streamable HTTP transport. No write tool can be called by this client.
class SidecareMcpClient
  class Error < StandardError; end
  ORIGIN = "https://www.sidecare.com".freeze
  RESOURCE = "#{ORIGIN}/mcp".freeze
  # /oauth/authorize sends a visitor without a BO session to the public site's sign-in, not the administrators'
  # one: the administrator opens the BO first (it asks for the BO sign-in when needed), then authorizes.
  BO_LOGIN_URL = "#{ORIGIN}/administration/dashboard".freeze
  STATUSES = %w[termination_initiated termination_waiting_for_signature termination_signed_in_analysis
    termination_signed_incomplete termination_signed_sent_to_insurer termination_canceled termination_sent_by_insuree
    terminated_by_insurer termination_in_preparation].freeze

  PAUSE_KEY = "sidecare-mcp-pause-v1".freeze
  PAUSE = 15.minutes
  MAX_PAUSE = 1.hour
  READ_EVERY = 5.minutes
  LIVE_HOURS = (9...18)
  class_attribute :pause_store, default: nil

  # The BO is shared with the operations team: Pilotage AM reads it on weekdays from 9:00 to 18:00 in Paris only.
  def self.live_window?(time = Time.current)
    paris = time.in_time_zone("Europe/Paris")
    !paris.saturday? && !paris.sunday? && LIVE_HOURS.cover?(paris.hour)
  end

  def self.store
    pause_store || Rails.cache
  end

  def self.paused_until
    until_at = store.read(PAUSE_KEY)
    until_at if until_at.is_a?(Numeric) && until_at > Time.current.to_i
  end

  # Overload, rate limit, outage or refused refresh: every web process stops calling the BO for a while.
  def self.pause!(duration, reason)
    duration = duration.to_i.clamp(PAUSE.to_i, MAX_PAUSE.to_i)
    until_at = Time.current.to_i + duration
    return if paused_until.to_i >= until_at

    Rails.logger.warn("[sidecare-mcp] Lectures BO suspendues #{duration / 60} min : #{reason}")
    store.write(PAUSE_KEY, until_at, expires_in: duration)
  end

  def self.resume!
    store.delete(PAUSE_KEY)
  end

  def self.ensure_not_paused!
    until_at = paused_until
    return unless until_at

    raise Error, "Lectures BO SideCare en pause jusqu'à #{Time.zone.at(until_at).in_time_zone('Europe/Paris').strftime('%Hh%M')}."
  end

  def self.retry_after(response)
    value = response["Retry-After"].to_s
    return 0 if value.empty?
    return value.to_i if value.match?(/\A\d+\z/)

    (Time.httpdate(value) - Time.current).to_i
  rescue ArgumentError
    0
  end

  def self.oauth(path, attributes = {}, json: false, **values)
    attributes = attributes.merge(values)
    request = Net::HTTP::Post.new(URI("#{ORIGIN}#{path}"))
    request["Accept"] = "application/json"
    if json
      request["Content-Type"] = "application/json"
      request.body = JSON.generate(attributes)
    else
      request.set_form_data(attributes)
    end
    body = JSON.parse(http(request).body)
    raise Error, "Réponse OAuth SideCare invalide." unless body.is_a?(Hash)
    body
  rescue JSON::ParserError
    raise Error, "Réponse OAuth SideCare invalide."
  end

  def self.http(request)
    response = Net::HTTP.start(request.uri.host, request.uri.port, use_ssl: true, open_timeout: 5, read_timeout: 10) do |http|
      http.request(request)
    end
    check!(response)
  rescue SocketError, SystemCallError, Timeout::Error, OpenSSL::SSL::SSLError => error
    pause!(PAUSE, error.is_a?(Timeout::Error) ? "délai dépassé" : "BO injoignable")
    raise Error, "MCP SideCare indisponible."
  end

  def self.check!(response)
    code = response.code.to_i
    pause!(retry_after(response), "HTTP #{code}") if code == 429 || code >= 500
    raise Error, "Connexion MCP SideCare refusée (HTTP #{response.code})." unless response.is_a?(Net::HTTPSuccess)
    raise Error, "Réponse MCP SideCare trop volumineuse." if response.body.to_s.bytesize > 1_000_000
    response
  end

  def initialize(connection: SidecareMcpConnection.current, transport: nil)
    @connection = connection
    @transport = transport || self.class.method(:http)
  end

  def terminations(from:, through:)
    raise Error, "Connexion MCP SideCare requise." unless @connection
    raise Error, "Synchronisation BI trop ancienne pour le direct (92 jours maximum)." unless (through - from).between?(0, 91)

    rows = []
    offset = 0
    loop do
      page = call("search_contract_terminations", from: from.iso8601, through: through.iso8601, limit: 50, offset: offset)
      pagination = page["pagination"]
      unless page["contract_terminations"].is_a?(Array) && pagination.is_a?(Hash) && [ true, false ].include?(pagination["has_more"])
        raise Error, "Page MCP des résiliations invalide."
      end
      rows.concat(page["contract_terminations"])
      return rows unless pagination["has_more"]
      next_offset = pagination["next_offset"]
      unless next_offset.is_a?(Integer) && next_offset > offset && next_offset <= 5_000
        raise Error, "Pagination MCP des résiliations invalide."
      end
      offset = next_offset
    end
  end

  private

  def call(name, arguments)
    raise Error, "Outil MCP non autorisé." unless name == "search_contract_terminations"

    2.times do |attempt|
      self.class.ensure_not_paused!
      @token = @connection.access_token(rejected_token: attempt == 1 ? @token : nil)
      begin
        unless @version
          @version = rpc("initialize", protocolVersion: "2025-03-26", capabilities: {},
            clientInfo: { name: "sidecare-pilotage-am", version: "1.0.0" })["protocolVersion"]
          raise Error, "Version MCP SideCare invalide." unless @version.is_a?(String) && @version.present?
        end
        result = rpc("tools/call", name: name, arguments: arguments)
        data = result["structuredContent"]
        if data.nil? && result["content"].is_a?(Array)
          data = result["content"].filter_map do |part|
            JSON.parse(part["text"]) if part.is_a?(Hash) && part["type"] == "text" && part["text"].is_a?(String)
          rescue JSON::ParserError
            nil
          end.find { |part| part.is_a?(Hash) && part.key?("contract_terminations") }
        end
        raise Error, "Contenu MCP des résiliations invalide." unless data.is_a?(Hash)
        return data
      rescue Error => error
        raise unless attempt.zero? && error.message.include?("HTTP 401")
        @version = nil
      end
    end
  end

  def rpc(method, params)
    id = SecureRandom.uuid
    request = Net::HTTP::Post.new(URI(RESOURCE))
    request["Authorization"] = "Bearer #{@token}"
    request["Content-Type"] = "application/json"
    request["Accept"] = "application/json, text/event-stream"
    request["MCP-Protocol-Version"] = @version if @version
    request.body = JSON.generate(jsonrpc: "2.0", id: id, method: method, params: params)
    self.class.ensure_not_paused!
    response = @transport.call(request)
    body = if response["Content-Type"].to_s.include?("text/event-stream")
      response.body.split(/\r?\n\r?\n/).filter_map do |event|
        data = event.lines.filter_map { |line| line.delete_prefix("data:").strip if line.start_with?("data:") }.join("\n")
        JSON.parse(data) unless data.empty?
      end.find { |message| message.is_a?(Hash) && message["id"] == id }
    else
      JSON.parse(response.body)
    end
    unless body.is_a?(Hash) && body["jsonrpc"] == "2.0" && body["id"] == id && !body["error"] &&
        body["result"].is_a?(Hash) && !body["result"]["isError"]
      raise Error, "Lecture MCP SideCare refusée."
    end
    body["result"]
  rescue JSON::ParserError, KeyError
    raise Error, "Réponse MCP SideCare invalide."
  end
end
