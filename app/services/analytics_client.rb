require "net/http"
require "json"

# Read-only access to SideCare Analytics (lounna-team/ai-sidecare-analytics) through its internal integration
# route, /api/integrations/salesoutbound/analytics/:resource: the same figures as its pages, computed and cached by
# Analytics itself. Authenticated by a shared service token (Analytics' DEAL_BO_LINK_SERVICE_TOKEN, set here as
# ANALYTICS_SERVICE_TOKEN) and the SideCare email of the person reading, which Analytics only checks for the domain.
#
#   admin-stats?view=arr  the rollup behind "Performance > ARR et primes": per sales, their deals; per contract, its
#                         premiums, ARR and source (byContract)
#   config                Analytics' settings, among them the health TSA rate used for the HT basis
class AnalyticsClient
  class Error < StandardError; end

  DEFAULT_URL = "https://ai-sidecare-analytics.osc-fr1.scalingo.io".freeze
  BASE_PATH = "/api/integrations/salesoutbound/analytics".freeze
  # Analytics answers from its own cache, but a cold year is recomputed inline (its route allows 10 minutes).
  READ_TIMEOUT = 300
  CACHE_TTL = 30.minutes

  def self.configured?
    ENV["ANALYTICS_SERVICE_TOKEN"].present?
  end

  def initialize(email:, base_url: ENV.fetch("ANALYTICS_URL", DEFAULT_URL), token: ENV["ANALYTICS_SERVICE_TOKEN"],
                 cache: Rails.cache, transport: nil)
    @email = email.to_s.strip.downcase
    @base_url = base_url.to_s.chomp("/")
    @token = token.to_s
    @cache = cache
    @transport = transport || method(:http)
  end

  # The "ARR et primes" rollup of a signature year. The same for everyone allowed to read it, hence cached by year.
  def arr_stats(year, force: false)
    fetch([ "analytics-arr-stats-v1", year ], force: force) do
      payload = get("admin-stats", view: "arr", year: year)
      rollup = payload["rollup"]
      unless rollup.is_a?(Hash) && rollup["bySales"].is_a?(Array) && rollup["byContract"].is_a?(Array) && payload["sales"].is_a?(Array)
        raise Error, "Réponse d'Analytics inattendue pour l'ARR #{year}."
      end
      payload
    end
  end

  # Analytics' current health TSA rate (for the years from 2026 on, see ArrEtPrimes.health_tsa_rate_for).
  def health_tsa_rate
    rate = fetch([ "analytics-config-v1" ]) { get("config") }["healthTsaRate"]
    rate.is_a?(Numeric) ? rate.to_f : nil
  end

  private

  def fetch(key, force: false, &block)
    @cache.delete(key) if force
    @cache.fetch(key, expires_in: CACHE_TTL, &block)
  end

  def get(resource, **params)
    raise Error, "Connexion à Analytics non configurée (ANALYTICS_SERVICE_TOKEN manquant)." if @token.blank?
    raise Error, "Connexion SideCare requise pour lire Analytics." unless @email.match?(/\A[^@\s]+@sidecare\.com\z/)

    uri = URI("#{@base_url}#{BASE_PATH}/#{resource}")
    uri.query = URI.encode_www_form(params) if params.any?
    request = Net::HTTP::Get.new(uri)
    request["Authorization"] = "Bearer #{@token}"
    request["x-salesoutbound-user"] = @email
    request["Accept"] = "application/json"
    body = JSON.parse(@transport.call(request))
    raise Error, "Réponse d'Analytics invalide." unless body.is_a?(Hash)
    raise Error, "Analytics : #{body["error"]}" if body["error"].present?

    body
  rescue JSON::ParserError
    raise Error, "Réponse d'Analytics invalide."
  end

  def http(request)
    response = Net::HTTP.start(request.uri.host, request.uri.port, use_ssl: request.uri.scheme == "https",
                               open_timeout: 10, read_timeout: READ_TIMEOUT) { |http| http.request(request) }
    return response.body if response.is_a?(Net::HTTPSuccess)

    message = begin
      JSON.parse(response.body.to_s)["error"]
    rescue JSON::ParserError, TypeError
      nil
    end
    raise Error, "Analytics a refusé la lecture (HTTP #{response.code}#{" : #{message}" if message.present?})."
  rescue SocketError, SystemCallError, Timeout::Error, OpenSSL::SSL::SSLError => error
    raise Error, "Analytics indisponible (#{error.class})."
  end
end
