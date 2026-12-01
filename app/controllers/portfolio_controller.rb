require "csv"

class PortfolioController < ApplicationController
  def show
    # A lecteur owns no portfolio - Mon portefeuille would just be an empty page, so Vue globale is their home.
    return redirect_to pilotage_path if current_user.read_only?

    # produit_deals/upsell_deals are separate has_many associations from :deals (each scoped by `type`), so
    # `includes(:deals)` wouldn't preload them - Company's own arr_initial/churned_arr/upsold_arr/final_arr
    # (used per row below) and @produit_deals all call them directly, one query per company otherwise.
    @companies = viewed_user.companies.includes(:produit_deals, :upsell_deals, :current_other_impacts).order(:name)
    @summary = PortfolioSummary.new(@companies, user: viewed_user)
    @produit_deals = @companies.flat_map(&:produit_deals).sort_by { |d| d.company.name }
    # Effective ownership, not company ownership - an upsell explicitly reassigned to viewed_user shows up
    # here even for a company they don't otherwise own, and one reassigned away from them doesn't, even for
    # one of their own companies. See Deal#effective_user / PortfolioSummary.
    @upsell_deals = @summary.upsell_deals.sort_by { |d| d.company.name }
    @other_impacts = @companies.flat_map(&:current_other_impacts).sort_by(&:id)
    @viewable_ams = current_user.privileged? ? User.assignable.order(:name) : nil
    @selectable_companies = current_user.privileged? ? Company.order(:name) : current_user.companies.order(:name)

    @evo_q = params[:evo_q].to_s.strip
    @evo_pager = TablePager.new(filter_by_name(@companies.to_a, @evo_q, &:name), params: params, prefix: "evo",
      sort_procs: {
        nom: ->(c) { TablePager.key(c.name) },
        arr_initial: ->(c) { TablePager.key(c.arr_initial) },
        churned: ->(c) { TablePager.key(c.churned_arr) },
        avg_increase_pct: ->(c) { TablePager.key(c.avg_increase_pct) },
        upsold: ->(c) { TablePager.key(c.upsold_arr) },
        other_impact: ->(c) { TablePager.key(c.other_impact_arr) },
        final_arr: ->(c) { TablePager.key(c.final_arr) },
        evolution_pct: ->(c) { TablePager.key(c.evolution_pct) }
      }, default_sort: :nom)

    @ren_q = params[:ren_q].to_s.strip
    @ren_produits = Array(params[:ren_produits]).reject(&:blank?)
    @ren_assureurs = Array(params[:ren_assureurs]).reject(&:blank?)
    @ren_taux_min = numeric_param(params[:ren_taux_min])
    @ren_taux_max = numeric_param(params[:ren_taux_max])
    @ren_statuts = Array(params[:ren_statuts]).reject(&:blank?)
    ren_rows = filtered_produit_deals
    # ARR-weighted like Company#avg_increase_pct, over every filtered row (not just the current page) so
    # the footer always reflects the full filtered set the admin is looking at.
    @ren_taux_avg = weighted_avg(ren_rows, :taux, :arr)
    @ren_pager = TablePager.new(ren_rows, params: params, prefix: "ren",
      sort_procs: {
        nom: ->(d) { TablePager.key(d.company.name) },
        produit: ->(d) { TablePager.key(d.produit) },
        college: ->(d) { TablePager.key(d.college) },
        assureur: ->(d) { TablePager.key(d.assureur) },
        identifiant: ->(d) { TablePager.key(d.identifiant) },
        arr: ->(d) { TablePager.key(d.arr.to_f) },
        taux: ->(d) { TablePager.key(d.taux.to_f) },
        statut_renouvellement: ->(d) { TablePager.key(d.statut_renouvellement) },
        risque_churn: ->(d) { TablePager.key(d.risque_churn) },
        a_resilier: ->(d) { TablePager.key(d.a_resilier ? 1 : 0) },
        final_arr: ->(d) { TablePager.key(d.final_arr) }
      }, default_sort: :nom)

    @ups_q = params[:ups_q].to_s.strip
    @ups_produits = Array(params[:ups_produits]).reject(&:blank?)
    @ups_statuts = Array(params[:ups_statuts]).reject(&:blank?)
    ups_rows = filter_by_name(@upsell_deals, @ups_q) { |d| d.company.name }
    ups_rows = ups_rows.select { |d| @ups_produits.include?(d.produit) } if @ups_produits.present?
    ups_rows = ups_rows.select { |d| @ups_statuts.include?(d.statut_signature) } if @ups_statuts.present?
    @ups_projection_total = ups_rows.sum { |d| d.projection.to_f }
    @ups_pager = TablePager.new(ups_rows, params: params, prefix: "ups",
      sort_procs: {
        nom: ->(d) { TablePager.key(d.company.name) },
        produit: ->(d) { TablePager.key(d.produit) },
        college: ->(d) { TablePager.key(d.college) },
        nombre_salaries: ->(d) { TablePager.key(d.nombre_salaries) },
        probabilite_signature: ->(d) { TablePager.key(d.probabilite_signature) },
        statut_signature: ->(d) { TablePager.key(d.statut_signature) },
        bonus_verse: ->(d) { TablePager.key(d.bonus_verse ? 1 : 0) },
        upsell_amount: ->(d) { TablePager.key(d.upsell_amount) },
        projection: ->(d) { TablePager.key(d.projection) }
      }, default_sort: :nom)
  end

  # Mirrors the "Renouvellement" table exactly (same filters, same rows, just unpaginated) but with every
  # ProduitDeal field, including identifiant - the table itself hides some of these behind sorting/paging.
  def export_produits
    @produit_deals = viewed_user.companies.includes(:produit_deals).order(:name).flat_map(&:produit_deals).sort_by { |d| d.company.name }
    @ren_q = params[:ren_q].to_s.strip
    @ren_produits = Array(params[:ren_produits]).reject(&:blank?)
    @ren_assureurs = Array(params[:ren_assureurs]).reject(&:blank?)
    @ren_taux_min = numeric_param(params[:ren_taux_min])
    @ren_taux_max = numeric_param(params[:ren_taux_max])
    @ren_statuts = Array(params[:ren_statuts]).reject(&:blank?)

    csv = CSV.generate(col_sep: ";") do |csv|
      header = [ "Nom", "Produit", "Collège", "Assureur" ]
      header << "ID externe" if current_user.admin?
      header.concat([ "ARR (€)", "Taux négocié (%)", "Statut de renouvellement", "% risque churn", "A résilier", "ARR final (€)", "AM" ])
      csv << header
      filtered_produit_deals.each do |d|
        row = [ d.company.name, d.produit, d.college, d.assureur ]
        row << d.identifiant if current_user.admin?
        row.concat([ d.arr, d.taux, d.statut_renouvellement, d.risque_churn, d.a_resilier ? "Oui" : "Non", d.final_arr, d.company.user.name ])
        csv << row
      end
    end

    # Excel (the realistic destination for this file) assumes the system codepage without a BOM, which
    # mangles every accented character ("Collège" → "CollÃ¨ge") - the export looked broken even though the
    # data was correct. Prepending the UTF-8 BOM makes Excel detect the encoding correctly.
    send_data "\xEF\xBB\xBF" + csv, filename: "produits-#{viewed_user.name.parameterize}-#{Date.current.iso8601}.csv",
      type: "text/csv; charset=utf-8"
  end

  private

  def filtered_produit_deals
    rows = filter_by_name(@produit_deals, @ren_q) { |d| d.company.name }
    rows = rows.select { |d| @ren_produits.include?(d.produit) } if @ren_produits.present?
    rows = rows.select { |d| @ren_assureurs.include?(d.assureur) } if @ren_assureurs.present?
    rows = rows.select { |d| d.taux.to_f >= @ren_taux_min } if @ren_taux_min
    rows = rows.select { |d| d.taux.to_f <= @ren_taux_max } if @ren_taux_max
    rows = rows.select { |d| @ren_statuts.include?(d.statut_renouvellement) } if @ren_statuts.present?
    rows
  end

  def filter_by_name(list, query)
    return list if query.blank?
    q = query.downcase
    list.select { |r| (block_given? ? yield(r) : r.name).to_s.downcase.include?(q) }
  end

  def weighted_avg(rows, value_method, weight_method)
    total_weight = rows.sum { |r| r.public_send(weight_method).to_f }
    return nil if total_weight <= 0

    rows.sum { |r| r.public_send(value_method).to_f * r.public_send(weight_method).to_f } / total_weight
  end
end
