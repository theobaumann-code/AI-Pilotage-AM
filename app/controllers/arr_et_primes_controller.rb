require "csv"

# "ARR et primes": the "Détail par deal" table of SideCare Analytics (Performance > ARR et primes), with Analytics' own
# figures (ArrEtPrimes, read through AnalyticsClient), narrowed by the date d'effet of the contracts and showing each
# deal's "Responsable AM" (ArrDealContext). Read-only, open to everyone like Vue globale; re-reading Analytics right
# away is left to the administrators and KAMs.
class ArrEtPrimesController < ApplicationController
  before_action :require_admin!, only: :refresh

  SORTS = {
    deal: ->(d) { d.name }, sales_name: ->(d) { d.sales_name }, am: ->(d) { d.am }, types: ->(d) { d.types.join(" + ") },
    banking_actor: ->(d) { d.banking_actor }, date_effet: ->(d) { d.date_effet },
    salaries_count: ->(d) { d.metric(:salaries_count) }, visible_employees: ->(d) { d.metric(:visible_employees) },
    primes: ->(d) { d.metric(:primes) }, commission_rate: ->(d) { d.metric(:commission_rate) }, arr: ->(d) { d.metric(:arr) },
    factured_primes: ->(d) { d.metric(:factured_primes) }, factured_arr: ->(d) { d.metric(:factured_arr) },
    source: ->(d) { d.source_info[:label] }
  }.freeze

  def show
    load_deals
    return unless @arr

    # Missing values stay last in either direction, as in Analytics.
    desc = params[:ap_dir] != "asc"
    sort_procs = SORTS.transform_values do |value|
      ->(d) { (v = value.call(d)).nil? ? [ desc ? 0 : 1, 0 ] : [ desc ? 1 : 0, v.is_a?(String) ? v.downcase : v ] }
    end
    @pager = TablePager.new(@rows, params: params.reverse_merge("ap_size" => 50), prefix: "ap", sort_procs: sort_procs,
                            default_sort: :arr, default_dir: "desc")
  end

  def export
    load_deals
    return redirect_to(arr_et_primes_path(request.query_parameters), alert: @error) unless @arr

    basis = @arr.basis
    csv = CSV.generate(col_sep: ";") do |out|
      out << [ "Commercial", "Responsable AM", "Deal", "Group ID", "Type groupe", "Risques", "Assureur", "Date d'effet", "Salariés", "Visibles",
               "Primes #{basis} retenues", "ARR #{basis} retenu", "Taux commission", "Primes #{basis} facturées", "ARR #{basis} facturé",
               "Source", "Détails source", "Fiabilité du prix", "Taille échantillon", "Références de tarification",
               "Groupes de référence (minimum)", "Version formule", "Calculé le", "Signature", "Backoffice" ]
      sorted_rows.each do |d|
        out << [ d.sales_name, d.am, d.name, d.group_id, d.group_type, d.types.join(" + "), d.banking_actor, d.date_effet,
                 d.salaries_count, d.visible_employees, (d.primes.round(2) unless d.unestimable?), (d.arr.round(2) unless d.unestimable?),
                 (d.commission_rate.round(4) unless d.unestimable?), d.factured_primes.round(2), d.factured_arr.round(2),
                 d.source_info[:label], d.source_details.join(" + "), (ArrEtPrimes::CONFIDENCE_LABELS[d.confidence] if d.confidence),
                 d.pricing_sample_size, d.pricing_references.join(" ; "), d.pricing_reference_groups, d.formula_versions.join(" + "),
                 d.calculated_at, d.signature_date, d.bo_url ]
      end
    end
    send_data "\xEF\xBB\xBF" + csv, filename: "deals-par-arr-#{basis.downcase}-#{@arr.year}.csv", type: "text/csv; charset=utf-8"
  end

  # Drops the cached rollup of the year: the next reading asks Analytics again.
  def refresh
    year = year_param
    AnalyticsClient.new(email: current_user.email).arr_stats(year, force: true)
    redirect_to arr_et_primes_path(request.query_parameters.except("authenticity_token")), notice: "Analytics relu pour #{year}."
  rescue AnalyticsClient::Error => error
    redirect_to arr_et_primes_path(annee: year), alert: error.message
  end

  private

  def year_param
    year = params[:annee].to_i
    ArrEtPrimes.years.include?(year) ? year : ArrEtPrimes.years.first
  end

  def date_param(name)
    Date.iso8601(params[name].to_s)
  rescue Date::Error
    nil
  end

  def load_deals
    @years = ArrEtPrimes.years
    @year = year_param
    @date_from = date_param(:effet_du)
    @date_to = date_param(:effet_au)
    @q = params[:q].to_s.strip
    @ranges = ArrEtPrimes::METRICS.to_h { |key, _| [ key, [ numeric_param(params["#{key}_min"]), numeric_param(params["#{key}_max"]) ] ] }
    unless AnalyticsClient.configured?
      @error = "Connexion à Analytics non configurée : renseignez ANALYTICS_SERVICE_TOKEN (le jeton de service DEAL_BO_LINK_SERVICE_TOKEN d'Analytics)."
      return
    end

    client = AnalyticsClient.new(email: current_user.email)
    payload = client.arr_stats(@year)
    @closing = payload.dig("rollup", "estimationAudit")
    begin
      context = ArrDealContext.new.read(**ArrEtPrimes.context_ids(payload))
    rescue BigQueryClient::QueryError => error
      @context_error = "Dates d'effet et Responsables AM indisponibles (#{error.message})."
    end
    @arr = ArrEtPrimes.new(payload, year: @year, basis: params[:base], team: params[:equipe], date_from: @date_from,
                           date_to: @date_to, health_tsa_rate: (client.health_tsa_rate rescue nil), context: context)
    @all_rows = @arr.deals
    @rows = ArrEtPrimes.filter_metrics(ArrEtPrimes.search(@all_rows, @q), @ranges)
    @totals = ArrEtPrimes.totals(@rows)
    @reliability = ArrEtPrimes.reliability_breakdown(@rows)
  rescue AnalyticsClient::Error => error
    @error = error.message
  end

  def sorted_rows
    key = SORTS.key?(params[:ap_sort].to_s.to_sym) ? params[:ap_sort].to_sym : :arr
    present, missing = @rows.partition { |d| !SORTS[key].call(d).nil? }
    present = present.sort_by { |d| (v = SORTS[key].call(d)).is_a?(String) ? v.downcase : v }
    present.reverse! unless params[:ap_dir] == "asc"
    present + missing
  end
end
