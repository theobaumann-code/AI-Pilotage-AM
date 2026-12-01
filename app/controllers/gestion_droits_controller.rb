# The AM roster and role-management actions used to live on Vue globale — split out because that page had
# grown too dense. Gated to whoever can add an AM in the first place (current_user.privileged?, i.e. Admin access, via
# require_admin! despite its name — see ApplicationController), since everything here is a rights-editing
# action, not a reporting view.
class GestionDroitsController < ApplicationController
  before_action :require_admin!

  def show
    @active_ams = User.active.order(:name)
    # produit_deals is a separate has_many association from :deals (its own `type` scope), so
    # `includes(:deals)` wouldn't preload it — every PortfolioSummary#count/arr_initial/etc. call below
    # would otherwise issue its own query per AM (see PilotageController for the same fix, same reason).
    @am_rows = @active_ams.map do |am|
      { am: am, summary: PortfolioSummary.new(am.companies.includes(:produit_deals), user: am) }
    end

    @am_q = params[:am_q].to_s.strip
    # The user-type filters: a role (NO_ROLE_FILTER for the users without one) and an access.
    @am_role = params[:am_role].to_s
    @am_access = User::ACCESS_LEVELS.include?(params[:am_access]) ? params[:am_access] : ""
    am_rows_filtered = @am_rows
    am_rows_filtered = am_rows_filtered.select { |r| r[:am].name.downcase.include?(@am_q.downcase) } if @am_q.present?
    if @am_role == NO_ROLE_FILTER
      am_rows_filtered = am_rows_filtered.select { |r| r[:am].poste.blank? }
    elsif User::POSTES.include?(@am_role)
      am_rows_filtered = am_rows_filtered.select { |r| r[:am].poste == @am_role }
    end
    am_rows_filtered = am_rows_filtered.select { |r| r[:am].access == @am_access } if @am_access.present?

    @account_limits = AccountLimit::SIDES.index_with { |side| AccountLimit.table(side) }
    @am_pager = TablePager.new(am_rows_filtered, params: params, prefix: "am",
      sort_procs: {
        nom: ->(r) { TablePager.key(r[:am].name) },
        role: ->(r) { TablePager.key(User::POSTES.index(r[:am].poste) || User::POSTES.size) },
        access: ->(r) { TablePager.key(User::ACCESS_LEVELS.index(r[:am].access)) },
        count: ->(r) { TablePager.key(r[:summary].count) },
        arr_initial: ->(r) { TablePager.key(r[:summary].arr_initial) },
        churned: ->(r) { TablePager.key(r[:summary].churned) },
        upsold: ->(r) { TablePager.key(r[:summary].upsold) },
        renewed_arr: ->(r) { TablePager.key(r[:summary].renewed_arr) },
        arr_final: ->(r) { TablePager.key(r[:summary].arr_final) },
        nrr: ->(r) { TablePager.key(r[:summary].nrr) },
        statut: ->(r) { TablePager.key(r[:summary].target_met? ? 1 : 0) }
      }, default_sort: :nom)
  end

  # The ceilings of accounts per person, by role, on the AM and CSM sides (AccountLimit).
  def account_limits
    overrides = AccountLimit.overrides_from(params.fetch(:limits, {}).permit(AccountLimit::SIDES.index_with { User::ROLE_KEYS.values.map(&:to_s) }))
    AppSetting.instance.update!(account_limits: overrides)
    redirect_to gestion_droits_path(anchor: "plafonds"), notice: "Plafonds de comptes enregistrés."
  rescue ArgumentError => e
    redirect_to gestion_droits_path(anchor: "plafonds"), alert: e.message
  end

  NO_ROLE_FILTER = "none".freeze
end
