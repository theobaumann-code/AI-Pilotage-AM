require "net/http"
require "json"

# Read-only access to HubSpot's CRM through the private app of Pilotage AM (HUBSPOT_PRIVATE_APP_TOKEN, set on Scalingo):
# the deal pipelines and their stages, the deals of one pipeline, and the deal owners (the sales) by id.
class HubspotClient
  class Error < StandardError; end

  BASE_URL = "https://api.hubapi.com".freeze
  # With the ARR estimated by Analytics (the source of "KAM Éligible") and written on each deal by its sync (DealArr).
  DEAL_PROPERTIES = (%w[dealname amount dealstage closedate createdate hubspot_owner_id hs_lastmodifieddate] + DealArr::PROPERTIES).freeze
  # HubSpot's search API stops at 10 000 results per query; past that, paging is refused.
  SEARCH_LIMIT = 10_000
  PAGE_SIZE = 100
  READ_TIMEOUT = 30

  Stage = Struct.new(:id, :label, :position, :closed, :won, keyword_init: true) do
    def lost?
      closed && !won
    end
  end
  Pipeline = Struct.new(:id, :label, :stages, keyword_init: true)

  def self.configured?
    ENV["HUBSPOT_PRIVATE_APP_TOKEN"].present?
  end

  def initialize(token: ENV["HUBSPOT_PRIVATE_APP_TOKEN"], transport: nil)
    @token = token.to_s
    @transport = transport || method(:http)
  end

  # The deal pipeline whose label matches (case, spaces and accents aside: "Sales PRO", "sales pro"), with its
  # stages in their board order. A stage is closed and won as HubSpot's metadata say (isClosed, probability 1).
  def pipeline(label)
    wanted = normalize(label)
    found = Array(get("/crm/v3/pipelines/deals")["results"]).find { |p| normalize(p["label"]) == wanted }
    raise Error, "Pipeline HubSpot « #{label} » introuvable." unless found

    stages = Array(found["stages"]).map do |s|
      meta = s["metadata"] || {}
      closed = meta["isClosed"].to_s == "true"
      Stage.new(id: s["id"].to_s, label: s["label"].to_s, position: s["displayOrder"].to_i, closed: closed,
                won: closed && meta["probability"].to_f >= 1.0)
    end
    Pipeline.new(id: found["id"].to_s, label: found["label"].to_s, stages: stages.sort_by(&:position))
  end

  # The deals of the pipeline: all those of an open stage, and those of a closed stage (signed or lost) closed on or
  # after closed_since - otherwise years of signed deals would fill the board.
  def deals(pipeline, closed_since:)
    open_ids = pipeline.stages.reject(&:closed).map(&:id)
    closed_ids = pipeline.stages.select(&:closed).map(&:id)
    groups = []
    groups << { filters: [ { propertyName: "dealstage", operator: "IN", values: open_ids } ] } if open_ids.any?
    if closed_ids.any?
      groups << { filters: [ { propertyName: "dealstage", operator: "IN", values: closed_ids },
                             { propertyName: "closedate", operator: "GTE", value: (closed_since.in_time_zone("UTC").to_i * 1000).to_s } ] }
    end
    return [] if groups.empty?

    groups.each { |g| g[:filters].unshift({ propertyName: "pipeline", operator: "EQ", value: pipeline.id }) }
    results = []
    after = nil
    loop do
      body = { filterGroups: groups, properties: DEAL_PROPERTIES, limit: PAGE_SIZE,
               sorts: [ { propertyName: "createdate", direction: "DESCENDING" } ] }
      body[:after] = after if after
      page = post("/crm/v3/objects/deals/search", body)
      results.concat(Array(page["results"]))
      after = page.dig("paging", "next", "after")
      break if after.blank? || after.to_i >= SEARCH_LIMIT
    end
    results.map { |r| { "id" => r["id"].to_s }.merge((r["properties"] || {}).slice(*DEAL_PROPERTIES)) }
  end

  # { deal id => { "arr_total" => …, "arr_sante" => …, "arr_prevoyance" => … } } for the deals asked, whatever their
  # pipeline or stage, read by batches of PAGE_SIZE (DealArr.from reads each). A deal HubSpot no longer has is left out.
  def deal_arrs(ids)
    ids.uniq.each_slice(PAGE_SIZE).each_with_object({}) do |slice, found|
      page = post("/crm/v3/objects/deals/batch/read", { properties: DealArr::PROPERTIES, inputs: slice.map { |id| { id: id } } })
      Array(page["results"]).each { |r| found[r["id"].to_s] = (r["properties"] || {}).slice(*DealArr::PROPERTIES) }
    end
  end

  # { owner id => "Prénom Nom" }. Empty when the private app may not read the owners (crm.objects.owners.read).
  def owners
    owner_records.to_h { |o| [ o["id"].to_s, owner_name(o) ] }
  rescue Error
    {}
  end

  # { "Prénom Nom" => email } of the owners (the sales), the names as owners gives them, to find a card's sales by
  # the name it carries. Empty when the owners can't be read.
  def owner_emails
    owner_records.each_with_object({}) { |o, emails| emails[owner_name(o)] = o["email"] if o["email"].present? }
  rescue Error
    {}
  end

  # The HubSpot account's id, to link each deal to its record; nil when it can't be read.
  def portal_id
    get("/account-info/v3/details")["portalId"]
  rescue Error
    nil
  end

  private

  def owner_records
    records = []
    after = nil
    loop do
      page = get("/crm/v3/owners", { limit: 500, after: after }.compact)
      records.concat(Array(page["results"]))
      after = page.dig("paging", "next", "after")
      break if after.blank?
    end
    records
  end

  def owner_name(owner)
    [ owner["firstName"], owner["lastName"] ].compact_blank.join(" ").presence || owner["email"]
  end

  def normalize(label)
    I18n.transliterate(label.to_s).downcase.gsub(/\s+/, " ").strip
  end

  def get(path, params = {})
    uri = URI("#{BASE_URL}#{path}")
    uri.query = URI.encode_www_form(params) if params.any?
    perform(Net::HTTP::Get.new(uri))
  end

  def post(path, body)
    req = Net::HTTP::Post.new(URI("#{BASE_URL}#{path}"))
    req["Content-Type"] = "application/json"
    req.body = JSON.generate(body)
    perform(req)
  end

  def perform(request)
    raise Error, "Connexion HubSpot non configurée (HUBSPOT_PRIVATE_APP_TOKEN manquant)." if @token.blank?

    request["Authorization"] = "Bearer #{@token}"
    request["Accept"] = "application/json"
    body = JSON.parse(@transport.call(request))
    raise Error, "Réponse HubSpot invalide." unless body.is_a?(Hash)

    body
  rescue JSON::ParserError
    raise Error, "Réponse HubSpot invalide."
  end

  def http(request)
    response = Net::HTTP.start(request.uri.host, request.uri.port, use_ssl: true, open_timeout: 10,
                               read_timeout: READ_TIMEOUT) { |http| http.request(request) }
    return response.body if response.is_a?(Net::HTTPSuccess)

    message = begin
      JSON.parse(response.body.to_s)["message"]
    rescue JSON::ParserError, TypeError
      nil
    end
    raise Error, "HubSpot a refusé la lecture (HTTP #{response.code}#{" : #{message}" if message.present?})."
  rescue SocketError, SystemCallError, Timeout::Error, OpenSSL::SSL::SSLError => error
    raise Error, "HubSpot indisponible (#{error.class})."
  end
end
