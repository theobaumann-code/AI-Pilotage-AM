# "Suivi de l'onboarding > Pipeline Sales PRO": HubSpot's "Sales PRO" deal pipeline as a Kanban, one column per stage of
# STAGES, so the Go clients and the signatures can be followed and each signed deal handed to an AM
# (HubspotDealAssignment). HubSpot is only read; its answer is cached a few minutes for everyone.
class SalesProBoard
  PIPELINE_LABEL = "Sales PRO".freeze
  # The only stages followed, in this order (matched to HubSpot's labels whatever their case and accents); the others
  # are neither read nor shown.
  STAGES = [ "En attente de décision client", "GO", "Résiliation signée", "Souscription effectuée" ].freeze
  # The stages whose deals are signed, hence to hand to an AM.
  SIGNED_STAGES = [ "Résiliation signée", "Souscription effectuée" ].freeze
  CACHE_TTL = 5.minutes
  # How far back HubSpot's closed stages go, by close date - the open stages always show every deal.
  PERIODS = { 1 => "1 mois", 3 => "3 mois", 6 => "6 mois", 12 => "12 mois" }.freeze
  DEFAULT_PERIOD = 3
  # The AM filter's value for the deals nobody is assigned to yet.
  NO_AM = "Sans AM".freeze

  Deal = Struct.new(:id, :name, :amount, :stage_id, :close_date, :created_on, :owner, :url, :assignment, keyword_init: true) do
    def am
      assignment&.user
    end
  end

  attr_reader :pipeline, :deals, :read_at, :period

  # Reads HubSpot (or its cached answer, unless force) for the stages and the deals closed within the period (months).
  def self.load(period: DEFAULT_PERIOD, force: false, client: HubspotClient.new, cache: Rails.cache, now: Time.current)
    period = PERIODS.key?(period) ? period : DEFAULT_PERIOD
    key = [ "hubspot-sales-pro-board-v2", period ]
    cache.delete(key) if force
    snapshot = cache.fetch(key, expires_in: CACHE_TTL) do
      pipeline = followed_stages(client.pipeline(PIPELINE_LABEL))
      { "pipeline" => pipeline.to_h.merge(stages: pipeline.stages.map(&:to_h)),
        "deals" => client.deals(pipeline, closed_since: now - period.months),
        "owners" => client.owners, "portal_id" => client.portal_id, "read_at" => now }
    end
    new(snapshot, period: period)
  end

  # The pipeline narrowed to STAGES, in their order, the SIGNED_STAGES marked won. None of them found: an error naming
  # the pipeline's stages, so a renamed stage shows at once.
  def self.followed_stages(pipeline)
    wanted = STAGES.map { |label| fold(label) }
    signed = SIGNED_STAGES.map { |label| fold(label) }
    kept = pipeline.stages.select { |s| wanted.include?(fold(s.label)) }.sort_by { |s| wanted.index(fold(s.label)) }
    if kept.empty?
      raise HubspotClient::Error, "Aucune des étapes suivies (#{STAGES.join(", ")}) dans le pipeline HubSpot « #{pipeline.label} » "                                   "(étapes : #{pipeline.stages.map(&:label).join(", ")})."
    end

    stages = kept.map { |s| HubspotClient::Stage.new(**s.to_h, won: signed.include?(fold(s.label))) }
    HubspotClient::Pipeline.new(id: pipeline.id, label: pipeline.label, stages: stages)
  end

  def self.fold(text)
    I18n.transliterate(text.to_s).downcase.squeeze(" ").strip
  end

  def initialize(snapshot, period: DEFAULT_PERIOD)
    @period = period
    @read_at = snapshot["read_at"]
    p = snapshot["pipeline"]
    @pipeline = HubspotClient::Pipeline.new(id: p[:id], label: p[:label], stages: p[:stages].map { |s| HubspotClient::Stage.new(**s) })
    owners = snapshot["owners"] || {}
    portal = snapshot["portal_id"]
    stage_ids = @pipeline.stages.map(&:id).to_set
    rows = Array(snapshot["deals"]).select { |d| stage_ids.include?(d["dealstage"].to_s) }
    assignments = HubspotDealAssignment.includes(:user, :assigned_by).where(hubspot_deal_id: rows.map { |d| d["id"] }).index_by(&:hubspot_deal_id)
    @deals = rows.map do |d|
      Deal.new(id: d["id"], name: d["dealname"].presence || "Deal ##{d["id"]}", amount: d["amount"].presence&.to_f,
               stage_id: d["dealstage"].to_s, close_date: parse_day(d["closedate"]), created_on: parse_day(d["createdate"]),
               owner: owners[d["hubspot_owner_id"].to_s], assignment: assignments[d["id"]],
               url: ("https://app.hubspot.com/contacts/#{portal}/record/0-3/#{d["id"]}" if portal))
    end
  end

  def stages
    @pipeline.stages
  end

  # The STAGES HubSpot doesn't have (renamed or removed), to say so above the board.
  def missing_stages
    found = stages.map { |s| self.class.fold(s.label) }
    STAGES.reject { |label| found.include?(self.class.fold(label)) }
  end

  def owner_options
    @deals.filter_map(&:owner).uniq.sort_by { |n| TablePager.key(n) }
  end

  def am_options
    [ NO_AM ] + @deals.filter_map { |d| d.am&.name }.uniq.sort_by { |n| TablePager.key(n) }
  end

  # The deals matching the search (deal or sales name), the sales and the AMs picked (NO_AM: not assigned yet).
  def filter(q: "", owners: [], ams: [])
    words = fold(q).split
    @deals.select do |d|
      (words.empty? || words.all? { |w| fold("#{d.name} #{d.owner}").include?(w) }) &&
        (owners.empty? || owners.include?(d.owner)) &&
        (ams.empty? || ams.include?(d.am&.name || NO_AM))
    end
  end

  # { stage id => deals }, the most recently closed (or created) first.
  def columns(deals)
    by_stage = deals.group_by(&:stage_id)
    stages.to_h do |s|
      [ s.id, by_stage.fetch(s.id, []).sort_by { |d| [ -(d.close_date || d.created_on || Date.new(2000)).jd, TablePager.key(d.name) ] } ]
    end
  end

  # The signed deals still waiting for an AM.
  def unassigned_won(deals)
    won = stages.select(&:won).map(&:id).to_set
    deals.select { |d| won.include?(d.stage_id) && d.assignment.nil? }
  end

  private

  def fold(text)
    self.class.fold(text)
  end

  def parse_day(value)
    return nil if value.blank?

    Time.iso8601(value.to_s).in_time_zone("Europe/Paris").to_date
  rescue ArgumentError
    Date.iso8601(value.to_s[0, 10]) rescue nil
  end
end
