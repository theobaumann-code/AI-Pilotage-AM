# The figures of "Dashboard CSM" and its sub-pages over a period, for some teams and agents - the first six pages of
# the Looker Studio report "BI - CSM", recomputed from csm_ticket_events with the report's own definitions:
# - Tickets reçus: tickets created in the period that got a public agent reply; Tickets résolus: tickets solved in it.
# - Tps de résolution moyen (j): mean full resolution time of the solved tickets, in business hours / 7.5.
# - Tps de première réponse (h): mean first reply time of the tickets received, in business hours.
# - Taux de réouverture: share of the solved tickets with metrics that were reopened, adjusted (x 0.52) as in Looker.
# - FCR (approx.): share of those solved at first contact (at most one reply, never reopened nor transferred);
#   Réponses par ticket: their mean number of public replies; Taux de transfert équipe: share moved to another team.
# - CSAT: positive ratings / (positive + negative) on the solved tickets.
# - Stock: tickets still open (new, open, pending, hold) among those created in the period; late when untouched for
#   3 business days or more, at risk at 2 (late tomorrow).
# Each evolution compares with the same dates a year earlier, as the Looker scorecards do.
class CsmDashboard
  BUSINESS_DAY_HOURS = 7.5
  REOPENING_ADJUSTMENT = 0.52
  # Zendesk only measures replies, reopenings and transfers per ticket since June 2026: the report's quality by agent
  # and its weekly first reply chart start there.
  METRICS_START = Date.new(2026, 6, 1)
  LATE_DAYS = 3
  MONTHS = %w[janv. févr. mars avr. mai juin juil. août sept. oct. nov. déc.].freeze
  AGE_TRANCHES = [ [ "0-2 j ouvrés", 0..2 ], [ "3-5 j ouvrés", 3..5 ], [ "6-10 j ouvrés", 6..10 ], [ "> 10 j ouvrés", 11.. ] ].freeze
  FIRST_REPLY_TRANCHES = [ [ "Moins de 1 h", ...1.0 ], [ "1 à 4 h", 1.0...4.0 ], [ "4 à 8 h", 4.0...8.0 ], [ "Plus de 8 h", 8.0.. ] ].freeze

  # The SQL behind every figure, summed over whatever rows a relation holds.
  STATS = {
    recus: "COUNT(*) FILTER (WHERE entrant)",
    resolus: "COUNT(*) FILTER (WHERE sortant)",
    stock: "COUNT(*) FILTER (WHERE en_stock)",
    avis_positifs: "COUNT(*) FILTER (WHERE avis_positif)",
    avis_negatifs: "COUNT(*) FILTER (WHERE avis_negatif)",
    analyses: "COUNT(*) FILTER (WHERE avec_metriques)",
    reouverts: "COUNT(*) FILTER (WHERE avec_metriques AND reouvert)",
    fcr: "COUNT(*) FILTER (WHERE avec_metriques AND fcr)",
    transferts: "COUNT(*) FILTER (WHERE avec_metriques AND transfert_equipe)",
    reponses: "COALESCE(SUM(nb_reponses) FILTER (WHERE avec_metriques), 0)",
    resolution_h: "AVG(resolution_ouvre_h) FILTER (WHERE sortant)",
    premiere_reponse_h: "AVG(premiere_reponse_ouvre_h) FILTER (WHERE entrant)"
  }.freeze

  attr_reader :start_date, :end_date, :equipes, :agents, :clients

  def initialize(start_date:, end_date:, equipes: [], agents: [], clients: [])
    @start_date = start_date
    @end_date = end_date
    @equipes = equipes
    @agents = agents
    @clients = clients
  end

  # The agents with a ticket in the period (and the chosen teams), as the report's Agent control lists them - not
  # everyone who ever had a CSM ticket.
  def self.agent_options(equipes = [], period = nil)
    scope = CsmTicketEvent.all
    scope = scope.where(jour: period) if period
    scope = scope.where(equipe: equipes) if equipes.any?
    scope.distinct.order(:agent).pluck(:agent)
  end

  # The clients of "Recap client": every organisation but SideCare's own and tickets with none, as in the report.
  def self.client_options
    external_clients(CsmTicketEvent.all).distinct.order(:organisation).pluck(:organisation)
  end

  def self.external_clients(relation)
    relation.where(client_interne: false).where.not(organisation: [ nil, "", CsmTicketEvent::NO_CLIENT ])
  end

  def today = Time.find_zone("Europe/Paris").today
  def previous_start = start_date.prev_year
  def previous_end = end_date.prev_year

  # ---- Vue d'ensemble ----

  def kpis
    @kpis ||= kpis_for(period)
  end

  def previous_kpis
    @previous_kpis ||= kpis_for(scope.where(jour: previous_start..previous_end))
  end

  # Evolution of a KPI against the same dates a year earlier, in %; nil when that one is zero or missing.
  def evolution(key)
    current = kpis[key]
    previous = previous_kpis[key]
    return if current.nil? || previous.nil? || previous.zero?

    ((current - previous) / previous.abs.to_f * 100).round(1)
  end

  # [{ month: Date, recus:, resolus: }] for every month of the period.
  def monthly
    sums = by(period, month_sql).transform_values { |s| s.slice(:recus, :resolus) }
    months.map { |month| { month: month }.merge(sums.fetch(month, { recus: 0, resolus: 0 })) }
  end

  # ---- Pilotage CSM ----

  def oldest_ticket_days
    oldest = stock_scope.minimum(:date_creation_stock)
    oldest && (today - oldest).to_i
  end

  def late_count = stock_scope.where("j_sans_maj_stock >= ?", LATE_DAYS).count
  def at_risk_count = stock_scope.where(j_sans_maj_stock: LATE_DAYS - 1).count

  def late_share
    stock = kpis[:stock]
    stock.positive? ? late_count * 100.0 / stock : nil
  end

  # Tickets in stock, the longest untouched first.
  def stock_tickets
    stock_scope.order(j_sans_maj_stock: :desc, date_creation_stock: :asc, ticket_id: :asc)
      .select(:ticket_id, :organisation, :status, :date_creation_stock, :agent, :j_sans_maj_stock)
  end

  def stock_by_age
    counts = stock_scope.group(:age_ouvres_stock).count
    AGE_TRANCHES.map { |label, range| { label: label, value: counts.sum { |age, n| range.cover?(age.to_i) ? n : 0 } } }
  end

  def stock_by_status
    counts = stock_scope.group(:status).count.each_with_object(Hash.new(0)) { |(status, n), h| h[CsmTicketEvent::STATUTS.fetch(status, status)] += n }
    total = counts.values.sum
    counts.sort_by { |_, n| -n }.map { |statut, n| { statut: statut, value: n, share: total.positive? ? n * 100.0 / total : 0 } }
  end

  # ---- Productivité CSM ----

  # One row per agent: tickets received and solved, share of the solved volume, CSAT and ratings.
  def activity_by_agent
    total = kpis[:resolus]
    by(period, :agent).map do |agent, s|
      { agent: agent, recus: s[:recus], resolus: s[:resolus], part: total.positive? ? s[:resolus] * 100.0 / total : nil,
        csat: csat(s), avis_positifs: s[:avis_positifs], avis_negatifs: s[:avis_negatifs] }
    end.select { |r| r[:recus].positive? || r[:resolus].positive? }.sort_by { |r| [ -r[:resolus], r[:agent] ] }
  end

  def stock_by_agent
    stock_scope.group(:agent).count.sort_by { |agent, n| [ -n, agent ] }.map { |agent, n| { agent: agent, value: n } }
  end

  # ---- Qualité CSM ----

  def quality
    @quality ||= quality_for(stats(period))
  end

  # By agent from June 2026 only, when Zendesk started measuring replies, reopenings and transfers.
  def quality_by_agent
    from = [ start_date, METRICS_START ].max
    return [] if from > end_date

    by(scope.where(jour: from..end_date), :agent).map { |agent, s| { agent: agent }.merge(quality_for(s)) }
      .select { |r| r[:analyses].positive? }.sort_by { |r| [ -r[:analyses], r[:agent] ] }
  end

  def quality_by_motif
    by(period, :cause_racine).map do |motif, s|
      { motif: motif.presence || CsmTicketEvent::NO_CLIENT }.merge(quality_for(s))
        .merge(resolution_jours: resolution_days(s), csat: csat(s))
    end.select { |r| r[:analyses].positive? }.sort_by { |r| [ -r[:analyses], r[:motif] ] }
  end

  # ---- Expérience client CSM ----

  def first_reply_hours
    @first_reply_hours ||= period.where(entrant: true).where.not(premiere_reponse_ouvre_h: nil)
  end

  def first_reply_by_tranche
    FIRST_REPLY_TRANCHES.map { |label, range| { label: label, value: first_reply_hours.where(premiere_reponse_ouvre_h: range).count } }
  end

  def first_reply_median
    first_reply_hours.pick(Arel.sql("PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY premiere_reponse_ouvre_h)"))&.to_f
  end

  def first_reply_under_4h
    total = first_reply_hours.count
    total.positive? ? first_reply_hours.where(premiere_reponse_ouvre_h: ...4.0).count * 100.0 / total : nil
  end

  def monthly_csat
    sums = by(period, month_sql)
    months.map { |month| { month: month, csat: sums[month] && csat(sums[month]) } }
  end

  # [{ week: Date (monday), median:, mean: }] since June 2026, in business hours.
  def weekly_first_reply
    from = [ start_date, METRICS_START ].max
    return [] if from > end_date

    week = Arel.sql("date_trunc('week', jour)::date")
    scope.where(jour: from..end_date, entrant: true).where.not(premiere_reponse_ouvre_h: nil).group(week).order(week)
      .pluck(week, Arel.sql("PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY premiere_reponse_ouvre_h)"), Arel.sql("AVG(premiere_reponse_ouvre_h)"))
      .map { |monday, median, mean| { week: monday, median: median.to_f, mean: mean.to_f } }
  end

  # ---- Recap client CSM ----

  def client_scope
    relation = self.class.external_clients(period)
    clients.any? ? relation.where(organisation: clients) : relation
  end

  def by_client
    by(client_scope, :organisation).map do |client, s|
      { client: client, recus: s[:recus], resolus: s[:resolus], csat: csat(s), avis: s[:avis_positifs] + s[:avis_negatifs],
        taux_reouverture: reopening_rate(s), resolution_jours: resolution_days(s), premiere_reponse_heures: s[:premiere_reponse_h] }
    end.sort_by { |r| [ -r[:recus], r[:client] ] }
  end

  def contact_motifs(limit = 10)
    client_scope.where(entrant: true).where.not(cause_racine: [ nil, "" ]).group(:cause_racine).count
      .sort_by { |motif, n| [ -n, motif ] }.first(limit).map { |motif, n| { label: motif, value: n } }
  end

  private

  def scope
    relation = CsmTicketEvent.all
    relation = relation.where(equipe: equipes) if equipes.any?
    relation = relation.where(agent: agents) if agents.any?
    relation
  end

  def period
    scope.where(jour: start_date..end_date)
  end

  def stock_scope
    period.where(en_stock: true)
  end

  def month_sql
    Arel.sql("date_trunc('month', jour)::date")
  end

  def months
    list = []
    month = start_date.beginning_of_month
    while month <= end_date
      list << month
      month = month.next_month
    end
    list
  end

  def stats(relation)
    STATS.keys.zip(relation.pick(*STATS.values.map { |sql| Arel.sql(sql) })).to_h.transform_values { |v| v.is_a?(BigDecimal) ? v.to_f : v }
  end

  # { group value => stats } for a relation grouped by a column or SQL expression.
  def by(relation, column)
    column = column.is_a?(Symbol) ? column : Arel.sql(column)
    relation.group(column).pluck(column, *STATS.values.map { |sql| Arel.sql(sql) })
      .to_h { |key, *values| [ key, STATS.keys.zip(values).to_h.transform_values { |v| v.is_a?(BigDecimal) ? v.to_f : v } ] }
  end

  def kpis_for(relation)
    s = stats(relation)
    { resolution_jours: resolution_days(s), taux_reouverture: reopening_rate(s), premiere_reponse_heures: s[:premiere_reponse_h],
      recus: s[:recus], resolus: s[:resolus], variation_stock: s[:recus] - s[:resolus], csat: csat(s), stock: s[:stock] }
  end

  def quality_for(s)
    analyses = s[:analyses]
    share = ->(n) { analyses.positive? ? n * 100.0 / analyses : nil }
    { analyses: analyses, taux_reouverture: reopening_rate(s), fcr: share.call(s[:fcr]),
      reponses_par_ticket: analyses.positive? ? s[:reponses].to_f / analyses : nil, taux_transfert: share.call(s[:transferts]) }
  end

  def reopening_rate(s)
    s[:analyses].positive? ? s[:reouverts] * 100.0 / s[:analyses] * REOPENING_ADJUSTMENT : nil
  end

  def resolution_days(s)
    s[:resolution_h] && s[:resolution_h] / BUSINESS_DAY_HOURS
  end

  def csat(s)
    ratings = s[:avis_positifs] + s[:avis_negatifs]
    ratings.positive? ? s[:avis_positifs] * 100.0 / ratings : nil
  end
end
