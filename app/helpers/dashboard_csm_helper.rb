# Formatting, links and charts shared by the "Dashboard CSM" pages.
module DashboardCsmHelper
  FILTER_KEYS = %w[du au equipes agents].freeze

  # The "Comment c'est calculé" detail of each KPI card, in BigQuery terms: the table, the fields used and the
  # calculation. Backquoted words are shown as code. Keep them in step with CsmDashboard and bi_csm_tickets_query.sql.
  CALCULATIONS = {
    resolution: "Table `ticket_metrics`, tickets `status IN ('solved', 'closed')` résolus sur la période (`solved_at`). "                 "Moyenne de `full_resolution_time_in_minutes` (`business`) ÷ 60 ÷ 7,5.",
    reouverture: "Table `ticket_metrics`, tickets résolus sur la période (`solved_at`). "                  "Nombre avec `reopens > 0` ÷ nombre avec `reopens` renseigné, × 0,52.",
    premiere_reponse: "Table `ticket_metrics`, tickets créés sur la période (`created_at`). "                       "Moyenne de `reply_time_in_minutes` (`business`) ÷ 60.",
    recus: "Table `zendesk_tickets`, `created_at` dans la période et `replies > 0` (`ticket_metrics`). Nombre de tickets.",
    resolus: "Table `zendesk_tickets`, `status IN ('solved', 'closed')`, `solved_at` dans la période et `replies > 0`. "              "Nombre de tickets.",
    variation: "Tickets reçus − tickets résolus.",
    csat: "Table `zendesk_tickets`, tickets résolus sur la période (`solved_at`). "           "Nombre `score_clean = 'good'` ÷ nombre `'good'` + `'bad'`.",
    stock: "Table `zendesk_tickets`, `created_at` dans la période et `status IN ('new', 'open', 'pending', 'hold')`. "            "Nombre de tickets.",
    plus_ancien: "Table `zendesk_tickets`, tickets en stock. Aujourd'hui − `MIN(created_at)`, en jours.",
    retard: "Table `zendesk_tickets`, tickets en stock. Nombre avec `updated_at` vieux de 3 jours ouvrés ou plus.",
    part_retard: "Tickets en retard ÷ stock actuel.",
    risque: "Table `zendesk_tickets`, tickets en stock. Nombre avec `updated_at` vieux d'exactement 2 jours ouvrés.",
    fcr: "Table `ticket_metrics`, tickets résolus sur la période (`solved_at`). Nombre avec `replies <= 1`, "          "`reopens = 0` et `group_stations <= 1` ÷ nombre avec `reopens` renseigné.",
    reponses: "Table `ticket_metrics`, tickets résolus sur la période (`solved_at`). "               "`SUM(replies)` ÷ nombre avec `reopens` renseigné.",
    transfert: "Table `ticket_metrics`, tickets résolus sur la période (`solved_at`). "                "Nombre avec `group_stations > 1` ÷ nombre avec `reopens` renseigné.",
    mediane: "Table `ticket_metrics`, tickets créés sur la période (`created_at`). "              "Médiane de `reply_time_in_minutes` (`business`) ÷ 60.",
    moins_4h: "Table `ticket_metrics`, tickets créés sur la période (`created_at`). "               "Nombre avec `reply_time_in_minutes` (`business`) < 240 ÷ nombre avec un délai mesuré."
  }.freeze

  # The "Comment c'est calculé" detail of a KPI card, its backquoted words as code.
  def csm_calculation(key)
    tag.p(safe_join(CALCULATIONS.fetch(key).split(/`([^`]+)`/).each_with_index.map { |part, i| i.odd? ? tag.code(part) : part }))
  end

  # The path of a sub-page with the current period, Équipe and Agent filters.
  def csm_page_path(action, extra = {})
    query = request.query_parameters.slice(*FILTER_KEYS).merge(extra.stringify_keys).compact_blank
    url_for(controller: "/dashboard_csm", action: action, only_path: true, **query.symbolize_keys)
  end

  def csm_num(value, precision = 0)
    value.nil? ? "-" : number_with_precision(value, precision: precision, delimiter: " ", separator: ",")
  end

  def csm_pct(value, precision = 2)
    value.nil? ? "-" : "#{csm_num(value, precision)} %"
  end

  # 3 300 -> "3,3 k", as the report labels its bars.
  def csm_kilo(value)
    return value.to_s if value < 1000

    "#{number_with_precision(value / 1000.0, precision: 1, separator: ",", strip_insignificant_zeros: true)} k"
  end

  def csm_date(date)
    date ? "#{date.day} #{CsmDashboard::MONTHS[date.month - 1]} #{date.year}" : "-"
  end

  def csm_month(date)
    "#{CsmDashboard::MONTHS[date.month - 1]} #{date.year}"
  end

  # A line chart in inline SVG: `labels` along the x axis, one polyline per series ({ name:, values:, css: }), a nil
  # value breaking its line. The y axis runs from `y_min` to `y_max`, with `ticks` gridlines labelled by `format`.
  def csm_line_chart(labels:, series:, y_min:, y_max:, ticks: 4, format: ->(v) { csm_num(v) }, label_every: 1)
    width = 640
    height = 240
    left = 44
    bottom = 28
    top = 10
    plot_w = width - left - 12
    plot_h = height - top - bottom
    span = (y_max - y_min).to_f.nonzero? || 1.0
    x = ->(i) { left + (labels.size > 1 ? plot_w * i / (labels.size - 1).to_f : plot_w / 2.0) }
    y = ->(v) { top + plot_h * (1 - (v.to_f.clamp(y_min, y_max) - y_min) / span) }

    grid = (0..ticks).map do |t|
      value = y_min + span * t / ticks
      tag.g do
        tag.line(x1: left, x2: width - 12, y1: y.call(value), y2: y.call(value), class: "csm-svg-grid") +
          tag.text(format.call(value), x: left - 6, y: y.call(value) + 4, class: "csm-svg-axis", "text-anchor": "end")
      end
    end
    x_labels = labels.each_with_index.filter_map do |label, i|
      next unless (i % label_every).zero?

      tag.text(label, x: x.call(i), y: height - 8, class: "csm-svg-axis", "text-anchor": "middle")
    end
    lines = series.flat_map do |s|
      segments = s[:values].each_with_index.chunk_while { |(a, _), (b, _)| !a.nil? && !b.nil? }.select { |seg| seg.first.first }
      paths = segments.map do |seg|
        tag.polyline(points: seg.map { |v, i| "#{x.call(i).round(1)},#{y.call(v).round(1)}" }.join(" "), class: "csm-svg-line #{s[:css]}")
      end
      dots = s[:values].each_with_index.filter_map do |v, i|
        next if v.nil?

        tag.circle(cx: x.call(i).round(1), cy: y.call(v).round(1), r: 3, class: "csm-svg-dot #{s[:css]}") do
          tag.title("#{labels[i]} - #{s[:name]} : #{format.call(v)}")
        end
      end
      paths + dots
    end

    tag.svg(viewBox: "0 0 #{width} #{height}", class: "csm-svg", role: "img",
            "aria-label": series.map { |s| s[:name] }.join(", ")) do
      safe_join(grid + x_labels + lines)
    end
  end
end
