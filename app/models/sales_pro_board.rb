# "Suivi de l'onboarding > Pipeline Sales PRO": HubSpot's "Sales PRO" deal pipeline as a Kanban, one column per stage of
# STAGES, so the Go clients and the signatures can be followed and each signed deal handed to an AM
# (HubspotDealAssignment). HubSpot is only read; its answer is cached a few minutes for everyone.
class SalesProBoard
  PIPELINE_LABEL = "Sales PRO".freeze
  # The only stages followed, in this order. Each is found by its HubSpot id, or failing that by its label (case,
  # accents, punctuation and emoji aside: "GO ! 🟢" is "GO"); the others are neither read nor shown. signed: its deals
  # are signed, hence to hand to an AM; go: its clients said yes, their onboarding is coming; pending: its clients
  # still have to decide (both weighed by a conversion rate in OnboardingTakt).
  STAGES = [
    { id: "decisionmakerboughtin", label: "Attente décision client", pending: true },
    { id: "1203669663", label: "GO", go: true },
    { id: "contractsent", label: "Résiliation Signée", signed: true },
    { id: "6b2f6007-9095-4e16-9ca9-e746699a793e", label: "Souscription effectuée", signed: true },
    { id: "2196576", label: "Souscription Signée", signed: true }
  ].freeze
  CACHE_TTL = 5.minutes
  # How far back HubSpot's closed stages go, by close date - the open stages always show every deal.
  PERIODS = { 1 => "1 mois", 3 => "3 mois", 6 => "6 mois", 12 => "12 mois" }.freeze
  DEFAULT_PERIOD = 3
  # The AM filter's value for the deals nobody is assigned to yet.
  NO_AM = "Sans AM".freeze
  # The exclusion filter's values (HubspotDealExclusion): the deals left as they are by default.
  EXCLUSIONS = { "non_exclues" => "Non exclues", "exclues" => "Exclues", "toutes" => "Toutes" }.freeze
  DEFAULT_EXCLUSION = "non_exclues".freeze
  # The estimated ARR (Analytics, on the HubSpot deal) under which a deal is excluded on its own, as if by hand: 4 800 €,
  # or 3 000 € for an account with only one of the two risks (Santé only, or Prévoyance only). A deal not estimated is kept.
  ARR_MIN = 4_800
  ARR_MIN_SINGLE_RISK = 3_000

  Deal = Struct.new(:id, :name, :amount, :stage_id, :close_date, :created_on, :owner, :url, :assignment, :exclusion,
                    :arr_total, :arr_sante, :arr_prevoyance, keyword_init: true) do
    def am
      assignment&.user
    end

    # Set aside by hand (HubspotDealExclusion), or by its estimated ARR unless reinstated by hand.
    def excluded?
      manually_excluded? || auto_excluded?
    end

    def manually_excluded?
      !exclusion.nil? && !exclusion.reinstated?
    end

    # Reinstated by hand: kept whatever its estimated ARR.
    def reinstated?
      exclusion&.reinstated? || false
    end

    # Under its ARR threshold and not reinstated by hand.
    def auto_excluded?
      arr_excluded? && !reinstated?
    end

    def estimated?
      !arr_total.nil?
    end

    # At most one of the two risks carries ARR.
    def single_risk?
      [ arr_sante, arr_prevoyance ].count { |a| a.to_f.positive? } <= 1
    end

    # The ARR threshold the deal is held to.
    def arr_threshold
      single_risk? ? ARR_MIN_SINGLE_RISK : ARR_MIN
    end

    # Under its ARR threshold, whatever was decided by hand.
    def arr_excluded?
      estimated? && arr_total < arr_threshold
    end
  end

  attr_reader :pipeline, :deals, :read_at, :period

  # Reads HubSpot (or its cached answer, unless force) for the stages and the deals closed within the period (months),
  # or since the closed_since date when given.
  def self.load(period: DEFAULT_PERIOD, closed_since: nil, force: false, client: HubspotClient.new, cache: Rails.cache,
                now: Time.current)
    period = PERIODS.key?(period) ? period : DEFAULT_PERIOD
    since = closed_since ? closed_since.in_time_zone("Europe/Paris").beginning_of_day : now - period.months
    key = [ "hubspot-sales-pro-board-v4", closed_since ? closed_since.iso8601 : period ]
    cache.delete(key) if force
    snapshot = cache.fetch(key, expires_in: CACHE_TTL) do
      pipeline = followed_stages(client.pipeline(PIPELINE_LABEL))
      { "pipeline" => pipeline.to_h.merge(stages: pipeline.stages.map(&:to_h)),
        "deals" => client.deals(pipeline, closed_since: since),
        "owners" => client.owners, "portal_id" => client.portal_id, "read_at" => now }
    end
    new(snapshot, period: period)
  end

  # The pipeline narrowed to STAGES, in their order, the signed ones marked won. None of them found: an error naming
  # the pipeline's stages, so a renamed stage shows at once.
  def self.followed_stages(pipeline)
    kept = STAGES.filter_map do |wanted|
      stage = pipeline.stages.find { |s| s.id == wanted[:id] } || pipeline.stages.find { |s| fold(s.label) == fold(wanted[:label]) }
      HubspotClient::Stage.new(**stage.to_h, won: wanted[:signed] == true) if stage
    end
    if kept.empty?
      raise HubspotClient::Error, "Aucune des étapes suivies (#{STAGES.map { |w| w[:label] }.join(", ")}) dans le pipeline HubSpot " \
                                  "« #{pipeline.label} » (étapes : #{pipeline.stages.map(&:label).join(", ")})."
    end

    HubspotClient::Pipeline.new(id: pipeline.id, label: pipeline.label, stages: kept.uniq(&:id))
  end

  # The STAGES entry of a HubSpot stage, by id or label.
  def self.wanted_for(stage)
    STAGES.find { |w| w[:id] == stage.id } || STAGES.find { |w| fold(w[:label]) == fold(stage.label) }
  end

  # A label reduced to its letters and digits: "GO ! 🟢" and "go" alike.
  def self.fold(text)
    I18n.transliterate(text.to_s).downcase.gsub(/[^a-z0-9]+/, " ").strip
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
    ids = rows.map { |d| d["id"] }
    assignments = HubspotDealAssignment.includes(:user, :assigned_by).where(hubspot_deal_id: ids).index_by(&:hubspot_deal_id)
    exclusions = HubspotDealExclusion.includes(:excluded_by).where(hubspot_deal_id: ids).index_by(&:hubspot_deal_id)
    @deals = rows.map do |d|
      Deal.new(id: d["id"], name: d["dealname"].presence || "Deal ##{d["id"]}", amount: d["amount"].presence&.to_f,
               stage_id: d["dealstage"].to_s, close_date: parse_day(d["closedate"]), created_on: parse_day(d["createdate"]),
               owner: owners[d["hubspot_owner_id"].to_s], assignment: assignments[d["id"]], exclusion: exclusions[d["id"]],
               arr_total: euros(d["arr_total"]), arr_sante: euros(d["arr_sante"]), arr_prevoyance: euros(d["arr_prevoyance"]),
               url: ("https://app.hubspot.com/contacts/#{portal}/record/0-3/#{d["id"]}" if portal))
    end
  end

  def stages
    @pipeline.stages
  end

  # The labels of the STAGES HubSpot doesn't have (removed), to say so above the board.
  def missing_stages
    STAGES.reject { |w| stages.any? { |s| s.id == w[:id] || self.class.fold(s.label) == self.class.fold(w[:label]) } }.map { |w| w[:label] }
  end

  def owner_options
    @deals.filter_map(&:owner).uniq.sort_by { |n| TablePager.key(n) }
  end

  def am_options
    [ NO_AM ] + @deals.filter_map { |d| d.am&.name }.uniq.sort_by { |n| TablePager.key(n) }
  end

  # The deals matching the search (deal or sales name), the sales and the AMs picked (NO_AM: not assigned yet), and the
  # exclusion (a key of EXCLUSIONS).
  def filter(q: "", owners: [], ams: [], exclusion: "toutes")
    words = fold(q).split
    @deals.select do |d|
      (words.empty? || words.all? { |w| fold("#{d.name} #{d.owner}").include?(w) }) &&
        (owners.empty? || owners.include?(d.owner)) &&
        (ams.empty? || ams.include?(d.am&.name || NO_AM)) &&
        (exclusion == "toutes" || d.excluded? == (exclusion == "exclues"))
    end
  end

  # { stage id => deals }, the most recently closed (or created) first.
  def columns(deals)
    by_stage = deals.group_by(&:stage_id)
    stages.to_h do |s|
      [ s.id, by_stage.fetch(s.id, []).sort_by { |d| [ -(d.close_date || d.created_on || Date.new(2000)).jd, TablePager.key(d.name) ] } ]
    end
  end

  # The ids of the stages of the Go clients, and of the signed deals.
  def go_stage_ids
    stages.select { |s| self.class.wanted_for(s)&.dig(:go) }.map(&:id)
  end

  def pending_stage_ids
    stages.select { |s| self.class.wanted_for(s)&.dig(:pending) }.map(&:id)
  end

  def signed_stage_ids
    stages.select(&:won).map(&:id)
  end

  # The signed deals still waiting for an AM, the excluded ones aside.
  def unassigned_won(deals)
    won = stages.select(&:won).map(&:id).to_set
    deals.select { |d| won.include?(d.stage_id) && d.assignment.nil? && !d.excluded? }
  end

  private

  def fold(text)
    self.class.fold(text)
  end

  # A HubSpot number property in euros; nil when empty or unreadable.
  def euros(value)
    Float(value.to_s) if value.present?
  rescue ArgumentError
    nil
  end

  def parse_day(value)
    return nil if value.blank?

    Time.iso8601(value.to_s).in_time_zone("Europe/Paris").to_date
  rescue ArgumentError
    Date.iso8601(value.to_s[0, 10]) rescue nil
  end
end
