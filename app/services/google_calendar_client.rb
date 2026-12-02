require "net/http"
require "json"

# Read-only access to a sales' Google Agenda, through the Google service account acting as that sales (domain-wide
# delegation: a Workspace admin grants the account's client id the calendar.events.readonly scope). Credentials in
# GOOGLE_CALENDAR_CREDENTIALS_JSON, else the Sheets service account's (GOOGLE_SHEETS_CREDENTIALS_JSON).
class GoogleCalendarClient
  class Error < StandardError; end

  SCOPE = "https://www.googleapis.com/auth/calendar.events.readonly".freeze
  BASE_URL = "https://www.googleapis.com/calendar/v3".freeze
  ZONE = "Europe/Paris".freeze

  Event = Struct.new(:title, :date, keyword_init: true)

  def self.credentials
    ENV["GOOGLE_CALENDAR_CREDENTIALS_JSON"].presence || ENV["GOOGLE_SHEETS_CREDENTIALS_JSON"].presence
  end

  def self.configured?
    credentials.present?
  end

  def initialize(credentials_json: self.class.credentials, transport: nil, token_provider: nil)
    @credentials_json = credentials_json
    @transport = transport || method(:http)
    @token_provider = token_provider || ->(email) { GoogleServiceAccount.access_token(@credentials_json, scope: SCOPE, subject: email) }
  end

  # The events of the primary agenda of email between from and to whose text matches query (Google's full-text
  # search), recurring ones expanded, each with its title and its day in Paris. Cancelled events are left out.
  def events(email, from:, to:, query:)
    raise Error, "Google Agenda non configuré (GOOGLE_CALENDAR_CREDENTIALS_JSON manquant)." if @credentials_json.blank?

    token = @token_provider.call(email)
    events = []
    page_token = nil
    loop do
      params = { q: query, timeMin: from.iso8601, timeMax: to.iso8601, singleEvents: true, orderBy: "startTime",
                 maxResults: 250, pageToken: page_token }.compact
      uri = URI("#{BASE_URL}/calendars/#{ERB::Util.url_encode(email)}/events")
      uri.query = URI.encode_www_form(params)
      request = Net::HTTP::Get.new(uri)
      request["Authorization"] = "Bearer #{token}"
      request["Accept"] = "application/json"
      body = JSON.parse(@transport.call(request))
      Array(body["items"]).each do |item|
        next if item["status"] == "cancelled"

        date = start_date(item["start"])
        events << Event.new(title: item["summary"].to_s, date: date) if date
      end
      page_token = body["nextPageToken"]
      break if page_token.blank?
    end
    events
  rescue JSON::ParserError
    raise Error, "Réponse Google Agenda invalide."
  rescue GoogleServiceAccount::Error => error
    raise Error, error.message
  end

  private

  def start_date(start)
    return if start.blank?
    return Date.iso8601(start["date"]) if start["date"].present?

    Time.iso8601(start["dateTime"]).in_time_zone(ZONE).to_date if start["dateTime"].present?
  rescue ArgumentError
    nil
  end

  def http(request)
    response = Net::HTTP.start(request.uri.host, request.uri.port, use_ssl: true, open_timeout: 5, read_timeout: 20) { |h| h.request(request) }
    return response.body if response.is_a?(Net::HTTPSuccess)

    raise Error, "Google Agenda a refusé la lecture (HTTP #{response.code})."
  rescue SocketError, SystemCallError, Timeout::Error, OpenSSL::SSL::SSLError => error
    raise Error, "Google Agenda indisponible (#{error.class})."
  end
end
