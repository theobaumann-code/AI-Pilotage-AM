require "csv"

# "Attribution portefeuille": how big each person's portfolio is, in number of accounts and ARR, and who is
# over the account ceiling - the app's version of the "CALCULS PTF" sheet (répartition + capacité). Admins and KAMs.
#
# Two views. "bi" (the default) prepares the next campaign from the BI: accounts and their AM as the BO has them
# (bi_accounts, see BiPortfolioSync), plus the unassigned accounts worth giving to an AM. "brut" is the current
# campaign as entered in the app (companies and their produits), kept as-is until it is closed into Historique.
#
# The BI view follows either the AMs' portfolios or the CSMs' (?suivi=csm, see PortfolioSuivi): same tables, built
# from each account's CSM in the BO instead of its AM. The raw view only knows AMs.
class AttributionPortefeuilleController < ApplicationController
  before_action :require_admin!

  VUES = %w[bi brut].freeze
  RISQUES = [ "Santé", "Prévoyance", "Double risque" ].freeze
  OPEN_UPSELL_STATUTS = [ "Non démarré", "En cours", UpsellDeal::GO_CLIENT ].freeze
  ROLES_ORDER = [ *User::POSTES_KAM, *User::POSTES_AM, "TL AM", "CSM", User::POSTE_USER_CARE_EXPERT, "TL Customer Care", "Head of CSM", User::NO_ROLE_LABEL, "Hors outil" ].freeze

  # The page's tables that can be exported ("sans_am" exists only in the BI view).
  EXPORTS = %w[repartition roles entreprises sans_am].freeze

  # The ARR brackets of the accounts followed (chart under the summary cards): [label, test on the account's ARR].
  TRANCHES_ARR = [
    [ "ARR < 5 000 €", ->(arr) { arr < 5_000 } ],
    [ "5 000 € – 20 000 €", ->(arr) { arr >= 5_000 && arr <= 20_000 } ],
    [ "ARR > 20 000 €", ->(arr) { arr > 20_000 } ]
  ].freeze

  # Each bracket with its number of accounts, their ARR and their share of the accounts, from every account's ARR.
  def self.tranches_arr(arrs)
    TRANCHES_ARR.map do |label, test|
      in_bracket = arrs.select(&test)
      { label: label, comptes: in_bracket.size, arr: in_bracket.sum,
        part: arrs.any? ? in_bracket.size * 100.0 / arrs.size : 0.0 }
    end
  end

  def show
    read_vue

    if @vue == "brut"
      @rows = brut_rows
      summarize_rows
      load_entreprises
    else
      @last_synced_at = BiAccount.last_synced_at
      @rows = bi_rows
      @arr_overrides = BiArrOverride.includes(:user).index_by { |o| [ o.kind, o.bi_id ] }
      summarize_rows
      load_bi_entreprises
      load_sans_am
    end
  end

  # One table of the page as CSV, as shown: same view, suivi, filters and sort, every page at once.
  def export
    read_vue
    table = params[:table].to_s
    return head :not_found unless EXPORTS.include?(table) && !(table == "sans_am" && @vue == "brut")

    case table
    when "repartition", "roles"
      @rows = @vue == "brut" ? brut_rows : bi_rows
      summarize_rows
    when "entreprises" then @vue == "brut" ? load_entreprises : load_bi_entreprises
    when "sans_am" then load_sans_am
    end

    header, lines = send("#{table}_csv")
    csv = CSV.generate(col_sep: ";") do |out|
      out << header
      lines.each { |line| out << line }
    end
    filename = [ "attribution", table.dasherize, @vue, (@suivi.key if @vue == "bi"), Date.current.iso8601 ].compact.join("-")
    send_data "\xEF\xBB\xBF" + csv, filename: "#{filename}.csv", type: "text/csv; charset=utf-8"
  end

  # Re-reads the BI right away instead of waiting for the scheduled sync - after a batch of reassignments in the BO.
  # In the background: a sync takes minutes and hundreds of MB, far beyond what a web request can afford.
  def sync_bi
    BiPortfolioSyncJob.perform_later
    redirect_to attribution_portefeuille_path, notice: "Synchronisation BI lancée : les données seront à jour d'ici quelques minutes."
  end

  # An account whose estimate departs legitimately from what is really invoiced: its ARR becomes the real invoicing
  # of every contract that has one, right away and on every later sync.
  def force_billed
    account = BiAccount.find(params[:account_id])
    override = BiArrOverride.find_or_initialize_by(kind: account.kind, bi_id: account.bi_id)
    if account.arr_forcable? && override.update(reason: params[:reason].to_s, user: current_user)
      account.apply_arr_variant!(true)
      redirect_back_or_to attribution_portefeuille_path, notice: "#{account.name} : ARR facturé appliqué."
    else
      redirect_back_or_to attribution_portefeuille_path,
        alert: override.errors.full_messages.to_sentence.presence || "#{account.name} n'a aucune facture à appliquer."
    end
  end

  def unforce_billed
    account = BiAccount.find(params[:account_id])
    BiArrOverride.where(kind: account.kind, bi_id: account.bi_id).delete_all
    account.apply_arr_variant!(false)
    redirect_back_or_to attribution_portefeuille_path, notice: "#{account.name} : ARR estimé rétabli."
  end

  private

  def read_vue
    @vue = VUES.include?(params[:vue]) ? params[:vue] : "bi"
    @annee = AppSetting.instance.annee_en_cours
    @suivi = @vue == "bi" ? PortfolioSuivi.from_param(params[:suivi]) : PortfolioSuivi.new("am")
  end

  # Each export returns [header, lines], with the columns of the table on screen (badges and bars as plain values).
  def repartition_csv
    brut = @vue == "brut"
    header = [ "Nom", "Rôle", "Comptes", ("Clients churnés" if brut), "Plafond", "Restant à attribuer", "Dans le rouge",
               "ARR (€)", "Panier moyen (€)", "% de l'ARR" ].compact
    lines = @pager.sorted.map do |r|
      [ r[:name], r[:role], r[:comptes], *([ r[:churned] ] if brut), r[:limit], r[:remaining], r[:over] ? "Oui" : "Non",
        r[:arr].round(2), r[:basket].round(2), r[:part].round(1) ]
    end
    [ header, lines ]
  end

  def roles_csv
    header = [ "Rôle", "Personnes", "Plafond / pers.", "Capacité max", "Comptes", "Restant à attribuer", "Dans le rouge", "ARR (€)" ]
    lines = @by_role.map do |g|
      [ g[:role], g[:people], g[:limit], g[:capacity], g[:comptes], g[:capacity] - g[:comptes], g[:over], g[:arr].round(2) ]
    end
    [ header, lines ]
  end

  def entreprises_csv
    bi = @vue == "bi"
    header = bi ? [ "Compte", "Type", @suivi.label, "Enjeu ARR (€)", "Source de l'ARR", "Risque couvert",
                    "Opportunité d'upsell", "Produit d'upsell", "Montant d'upsell (€)" ]
                : [ "Entreprise", "AM", "Enjeu ARR (€)", "Risque couvert", "Opportunité d'upsell", "Montant d'upsell (€)", "Churné" ]
    lines = @ent_pager.sorted.map do |r|
      upsell = r[:upsell] ? "Oui" : "Non"
      amount = r[:upsell] ? r[:upsell_amount].round(2) : nil
      if bi
        [ r[:name], r[:account].kind_label, r[:am_name], r[:arr].round(2), arr_source_csv(r[:account]), r[:risque],
          upsell, (r[:upsell_produit] if r[:upsell]), amount ]
      else
        [ r[:name], r[:am_name], r[:arr].round(2), r[:risque], upsell, amount, r[:churned] ? "Oui" : "Non" ]
      end
    end
    [ header, lines ]
  end

  def sans_am_csv
    header = [ "Compte", "SIREN", "Type", "ARR (€)", "Source de l'ARR", "Risque couvert", "Santé standard", "Salariés" ]
    lines = @sam_pager.sorted.map do |a|
      [ a.name, a.siren, a.kind_label, a.arr.to_f.round(2), arr_source_csv(a), a.risque, a.has_standard_sante ? "Oui" : "Non",
        a.employees_count ]
    end
    [ header, lines ]
  end

  # The ARR badge of the page: "Facturé", "Estimé", "Mixte"... or "Facturé forcé".
  def arr_source_csv(account)
    account.arr_forced ? "Facturé forcé" : account.arr_source_label&.dig(:compact)
  end

  # Everyone who carries - or could carry - a portfolio: AMs, KAMs and team leads, plus anyone who has
  # accounts (an admin with none isn't a portfolio holder and would only inflate the capacity).
  def portfolio_holder?(user, accounts)
    user.role.in?(@suivi.portfolio_roles) || accounts.any?
  end

  def brut_rows
    companies_by_user = Company.includes(:produit_deals).group_by(&:user_id)
    User.assignable.order(:name).filter_map do |user|
      accounts = companies_by_user[user.id] || []
      next unless portfolio_holder?(user, accounts)

      brut_row(user, accounts)
    end
  end

  # An account is a client the person still has to look after: one whose produits aren't all churned (a client
  # without any produit yet counts). ARR is that of the produits still alive.
  def brut_row(user, companies)
    fully_churned, active = companies.partition { |c| c.produit_deals.any? && c.produit_deals.all?(&:churned?) }
    arr = active.sum { |c| c.produit_deals.reject(&:churned?).sum { |d| d.arr.to_f } }
    row(user: user, name: user.name, role: user.role_label, limit: @suivi.account_limit(user.role),
      comptes: active.size, churned: fully_churned.size, arr: arr,
      arrs: active.map { |c| c.produit_deals.reject(&:churned?).sum { |d| d.arr.to_f } })
  end

  # The BO names each account's AM (or CSM) by their e-mail, matched to the app's users. A holder the BO knows but the
  # app doesn't (or not as an active user) still gets a row - their accounts must not silently vanish from the totals.
  def bi_rows
    accounts_by_email = BiAccount.with_holder(@suivi).active.group_by { |a| @suivi.email_of(a) }
    rows = @suivi.users.order(:name).filter_map do |user|
      accounts = accounts_by_email.delete(user.email.downcase) || []
      next unless portfolio_holder?(user, accounts)

      bi_row(accounts, user: user, name: user.name, role: user.role_label, limit: @suivi.account_limit(user.role))
    end
    rows + accounts_by_email.map do |email, accounts|
      bi_row(accounts, user: nil, name: @suivi.name_of(accounts.first) || email, role: "Hors outil", limit: @suivi.hors_outil_limit)
    end
  end

  # Accounts without any active contract never get here (BiAccount.active); ARR is the BI's (see BiAccount).
  def bi_row(accounts, **attrs)
    arrs = accounts.map { |a| a.arr.to_f }
    row(**attrs, comptes: accounts.size, churned: 0, arr: arrs.sum, arrs: arrs)
  end

  # arrs: each account's ARR, for the ARR brackets chart.
  def row(user:, name:, role:, limit:, comptes:, churned:, arr:, arrs:)
    { user: user, name: name, role: role, comptes: comptes, churned: churned, arr: arr, arrs: arrs,
      basket: comptes > 0 ? arr / comptes : 0.0, limit: limit, remaining: limit - comptes, over: comptes > limit }
  end

  def summarize_rows
    total_arr = @rows.sum { |r| r[:arr] }
    @rows.each { |r| r[:part] = total_arr > 0 ? r[:arr] / total_arr * 100 : 0.0 }

    @over = @rows.select { |r| r[:over] }.sort_by { |r| -r[:comptes] }
    @totals = {
      comptes: @rows.sum { |r| r[:comptes] }, arr: total_arr, people: @rows.size,
      capacity: @rows.sum { |r| r[:limit] }, churned: @rows.sum { |r| r[:churned] }
    }
    @totals[:remaining] = @totals[:capacity] - @totals[:comptes]
    @totals[:basket] = @totals[:comptes] > 0 ? total_arr / @totals[:comptes] : 0.0
    @tranches = self.class.tranches_arr(@rows.flat_map { |r| r[:arrs] })
    @by_role = ROLES_ORDER.filter_map do |label|
      group = @rows.select { |r| r[:role] == label }
      next if group.empty?

      { role: label, people: group.size, capacity: group.sum { |r| r[:limit] }, limit: group.first[:limit], comptes: group.sum { |r| r[:comptes] },
        arr: group.sum { |r| r[:arr] }, over: group.count { |r| r[:over] } }
    end

    @pager = TablePager.new(@rows, params: params.merge(attr_size: 100), prefix: "attr",
      sort_procs: {
        nom: ->(r) { TablePager.key(r[:name]) },
        role: ->(r) { TablePager.key(r[:role]) },
        comptes: ->(r) { TablePager.key(r[:comptes]) },
        restant: ->(r) { TablePager.key(r[:remaining]) },
        arr: ->(r) { TablePager.key(r[:arr]) },
        panier: ->(r) { TablePager.key(r[:basket]) },
        part: ->(r) { TablePager.key(r[:part]) }
      }, default_sort: :comptes, default_dir: "desc")
  end

  def read_entreprise_filters
    @ent_q = params[:ent_q].to_s.strip
    @ent_ams = Array(params[:ent_ams]).reject(&:blank?)
    @ent_risques = Array(params[:ent_risques]).reject(&:blank?)
    @ent_upsell = params[:ent_upsell].present?
  end

  # Filters by name / AM / risque / upsell, then sorts + pages. Rows carry :name, :am_name, :arr, :risque,
  # :upsell and :upsell_amount whichever view built them.
  def page_entreprises(all)
    @ent_available_ams = all.map { |r| r[:am_name] }.uniq.sort
    rows = all
    rows = rows.select { |r| r[:name].downcase.include?(@ent_q.downcase) } if @ent_q.present?
    rows = rows.select { |r| @ent_ams.include?(r[:am_name]) } if @ent_ams.present?
    rows = rows.select { |r| @ent_risques.include?(r[:risque]) } if @ent_risques.present?
    rows = rows.select { |r| r[:upsell] } if @ent_upsell
    @ent_total = { count: rows.size, arr: rows.sum { |r| r[:arr] }, upsell: rows.count { |r| r[:upsell] },
                   upsell_amount: rows.sum { |r| r[:upsell_amount] } }

    @ent_pager = TablePager.new(rows, params: params.reverse_merge("ent_size" => 50), prefix: "ent",
      sort_procs: {
        nom: ->(r) { TablePager.key(r[:name]) },
        am: ->(r) { TablePager.key(r[:am_name]) },
        arr: ->(r) { TablePager.key(r[:arr]) },
        risque: ->(r) { TablePager.key(r[:risque]) },
        upsell: ->(r) { TablePager.key(r[:upsell] ? r[:upsell_amount] : -1) }
      }, default_sort: :arr, default_dir: "desc")
  end

  # Every company, one row each: its AM, its ARR stake (produits still alive), the risk(s) it is covered for
  # and whether an upsell is still open on it.
  def load_entreprises
    read_entreprise_filters
    page_entreprises(Company.includes(:user, :produit_deals, :upsell_deals).map { |company| entreprise_row(company) })
  end

  def entreprise_row(company)
    alive = company.produit_deals.reject(&:churned?)
    produits = alive.map(&:produit).uniq
    risque = if produits.include?("Mutuelle") && produits.include?("Prévoyance") then "Double risque"
    elsif produits.include?("Mutuelle") then "Santé"
    elsif produits.include?("Prévoyance") then "Prévoyance"
    end
    open_upsells = company.upsell_deals.select { |u| OPEN_UPSELL_STATUTS.include?(u.statut_signature) }
    { company: company, name: company.name, am: company.user, am_name: company.user.name, arr: alive.sum { |d| d.arr.to_f },
      risque: risque, churned: company.produit_deals.any? && alive.empty?,
      upsell: open_upsells.any?, upsell_amount: open_upsells.sum(&:upsell_amount).to_f }
  end

  # Every BI account that has an AM (or a CSM) and an active contract, with the same follow-up data as the raw view:
  # ARR, risk covered, and the upsell opportunity - the risk it doesn't hold yet, valued on its headcount. :am_name is
  # the holder's name whichever the suivi.
  def load_bi_entreprises
    read_entreprise_filters
    accounts = BiAccount.with_holder(@suivi).active.to_a
    names = User.where(email: accounts.map { |a| @suivi.email_of(a) }.uniq).to_h { |u| [ u.email.downcase, u.name ] }
    page_entreprises(accounts.map do |account|
      email = @suivi.email_of(account)
      { account: account, name: account.name.to_s, am_name: names[email] || @suivi.name_of(account) || email,
        arr: account.arr.to_f, risque: account.risque, churned: false,
        upsell: account.upsell?, upsell_produit: account.upsell_produit, upsell_amount: account.upsell_amount }
    end)
  end

  def load_sans_am
    @sam_q = params[:sam_q].to_s.strip
    all = BiAccount.sans_holder(@suivi).to_a
    @sam_all_total = { count: all.size, arr: all.sum { |a| a.arr.to_f } }
    rows = @sam_q.present? ? all.select { |a| a.name.to_s.downcase.include?(@sam_q.downcase) } : all
    @sam_total = { count: rows.size, arr: rows.sum { |a| a.arr.to_f } }

    @sam_pager = TablePager.new(rows, params: params.reverse_merge("sam_size" => 10), prefix: "sam",
      sort_procs: {
        nom: ->(a) { TablePager.key(a.name) },
        type: ->(a) { TablePager.key(a.kind_label) },
        arr: ->(a) { TablePager.key(a.arr.to_f) },
        risque: ->(a) { TablePager.key(a.risque) },
        nombre_salaries: ->(a) { TablePager.key(a.employees_count) }
      }, default_sort: :arr, default_dir: "desc")
  end
end
