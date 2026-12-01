require "csv"

# "Projection portefeuille": next campaign's portfolios, starting from the BI's real assignment, with temporary
# what-ifs on top - AMs leaving, fictitious recruits, accounts moved in bulk (see PortfolioProjection). Admins and KAMs,
# like "Attribution portefeuille". Fully separate from every other page: nothing here changes the BO or any KPI.
#
# Two independent projections, one per suivi (?suivi=csm, see PortfolioSuivi): the AMs' portfolios and the CSMs'. Every
# action works on the projection of the suivi it is sent with, and resetting one leaves the other untouched.
class ProjectionPortefeuilleController < ApplicationController
  before_action :require_admin!
  before_action :set_suivi

  # Query params kept across a bulk action, so the page comes back with the same filters / sort / page.
  KEPT_PARAMS = %w[suivi pc_q pc_arr_min pc_arr_max pc_concerned_open pc_movements_open pc_owners_open pc_bo_open pc_risques_open pc_others_open pc_modified pc_sm pc_sort pc_dir pc_page
                   pc_size ps_q ps_risques_open ps_others_open ps_sm ps_sort ps_dir ps_page ps_size proj_sort proj_dir proj_open equipe_open].freeze
  KEPT_ARRAY_PARAMS = %i[pc_concerned pc_movements pc_owners pc_bo pc_risques pc_others ps_risques ps_others].freeze

  # The movements an account can show in "Comptes en projection" (see #movements for the whole list).
  NO_MOVEMENT = "Aucun mouvement".freeze
  TERMINATED_MOVEMENT = "Résilié".freeze
  TEAM_MOVEMENT = "Confié à une équipe".freeze

  def show
    @annee = AppSetting.instance.annee_en_cours
    @last_synced_at = BiAccount.last_synced_at
    @projection = PortfolioProjection.new(suivi: @suivi)
    load_rows
    load_comptes
    load_sans_am
  end

  def bulk
    projection = @projection = PortfolioProjection.new(suivi: @suivi)
    keys = if params[:all_filtered] == "1"
      (params[:table] == "sans_am" ? filtered_sans_am(projection) : filtered_comptes(projection)).map(&:account_key)
    else
      Array(params[:keys])
    end
    result = projection.apply!(keys, action: params[:bulk_action].to_s, target: params[:target].presence, by: current_user)
    notice = "#{result[:done]} compte#{"s" if result[:done] > 1} mis à jour dans la projection."
    if result[:skipped] > 0
      notice += " #{result[:skipped]} ignoré#{"s" if result[:skipped] > 1} (un compte sans #{who} dans le BO ne peut pas aller à une recrue ni être mis en réserve)."
    end
    redirect_to back_path(params[:table]), notice: notice
  rescue PortfolioProjection::Error => error
    redirect_to back_path(params[:table]), alert: error.message
  end

  # From an account in "Répartition projetée": changes who follows it on the other side (its CSM on the AM page, its
  # AM on the CSM page) in that side's projection - target "revert" gives it back to the BO's - then comes back to
  # this page, with the holder's list still open (proj_open).
  # side "own": the account's holder in this page's projection instead (its AM on the AM page, its CSM on the CSM
  # one), which can also be taken off them ("reserve": to reassign).
  def assign_holder
    own = params[:side] == "own"
    projection = own ? PortfolioProjection.new(suivi: @suivi) : PortfolioProjection.new(suivi: @suivi.other)
    role = own ? who : other_who
    target = params[:target].to_s
    action = if target == "revert" then "revert"
    elsif target == "reserve" && own then "reserve"
    else "assign"
    end
    result = projection.apply!([ params[:key].to_s ], action: action, target: target.presence, by: current_user)
    if result[:done] > 0
      account = projection.active_accounts.find { |a| PortfolioProjection.key_of(a) == params[:key] }
      redirect_to back_path("repartition"), notice: "#{account&.name || "Compte"} : #{role} projeté mis à jour."
    else
      redirect_to back_path("repartition"),
        alert: "Un compte sans #{role} dans le BO ne peut aller ni à une recrue, ni dans « À réattribuer »."
    end
  rescue PortfolioProjection::Error => error
    redirect_to back_path("repartition"), alert: error.message
  end

  def toggle_departure
    user = @suivi.users.find(params[:user_id])
    departure = Projection::Departure.for_suivi(@suivi).find_by(user: user)
    if departure
      departure.destroy!
      notice = "#{user.name} reste dans la projection : ses comptes du BO lui reviennent."
    else
      Projection::Departure.create!(user: user, suivi: @suivi.key)
      notice = "#{user.name} est sortant(e) : ses comptes passent dans « À réattribuer »."
    end
    redirect_to back_path("equipe"), notice: notice
  end

  def create_recruit
    recruit = Projection::Recruit.new(name: params[:name], role: params[:role], suivi: @suivi.key)
    if recruit.save
      redirect_to back_path("equipe"), notice: "#{recruit.name} ajouté(e) à la projection."
    else
      redirect_to back_path("equipe"), alert: recruit.errors.full_messages.to_sentence
    end
  end

  # Renames a recruit - e.g. once the person is actually hired - keeping their role and accounts.
  def update_recruit
    recruit = Projection::Recruit.for_suivi(@suivi).find(params[:recruit_id])
    previous = recruit.name
    if recruit.update(name: params[:name])
      redirect_to back_path("equipe"), notice: "#{previous} s'appelle désormais #{recruit.name}."
    else
      redirect_to back_path("equipe"), alert: recruit.errors.full_messages.to_sentence
    end
  end

  def destroy_recruit
    recruit = Projection::Recruit.for_suivi(@suivi).find(params[:recruit_id])
    recruit.destroy!
    redirect_to back_path("equipe"), notice: "#{recruit.name} retiré(e) : ses comptes reviennent à leur #{who} du BO."
  end

  def create_team
    team = Projection::Team.new(name: params[:name], suivi: @suivi.key)
    if team.save
      redirect_to back_path("equipe"), notice: "Équipe #{team.name} ajoutée à la projection."
    else
      redirect_to back_path("equipe"), alert: team.errors.full_messages.to_sentence
    end
  end

  def destroy_team
    team = Projection::Team.for_suivi(@suivi).find(params[:team_id])
    team.destroy!
    redirect_to back_path("equipe"), notice: "Équipe #{team.name} retirée : ses comptes reviennent à leur #{who} du BO."
  end

  # Starts the suivi's projection over from the BO: its departures, recruits, teams and moves are dropped - the other
  # suivi's projection stays as it is.
  def destroy
    [ Projection::Move, Projection::Departure, Projection::Recruit, Projection::Team ].each { |model| model.for_suivi(@suivi).delete_all }
    redirect_to projection_portefeuille_path(suivi: @suivi), notice: "Projection #{who} réinitialisée : elle reprend l'attribution du BO."
  end

  # The "plan de mouvements": every account whose projected holder differs from the BO - what to enter in the BO
  # once the projection is decided.
  def export
    projection = @projection = PortfolioProjection.new(suivi: @suivi)
    csv = CSV.generate(col_sep: ";") do |out|
      out << [ "Compte", "Type", "SIREN", "#{who} dans le BO", "#{who} projeté", "Mouvement", "Statut", "ARR (€)", "Risque couvert",
               "#{other_who} projeté" ]
      projection.tracked_entries.select(&:moved?).sort_by { |e| [ projection.label(e.bo_key), e.account.name.to_s ] }.each do |e|
        out << [ e.account.name, e.account.kind_label, e.account.siren, projection.label(e.bo_key), projection.label(e.key),
                 movement_label(e), status_label(e), e.account.arr.to_f.round(2), e.account.risque, other_labels(e)[:projected] ]
      end
    end
    filename = "plan-mouvements-projection-#{"csm-" if @suivi.csm?}#{Date.current.iso8601}.csv"
    send_data "\xEF\xBB\xBF" + csv, filename: filename, type: "text/csv; charset=utf-8"
  end

  # "Répartition projetée" as an Excel file, sorted as on the page: one sheet with each holder's totals, one with each
  # holder's projected accounts (the "Voir les comptes" lists).
  def export_repartition
    @projection = PortfolioProjection.new(suivi: @suivi)
    load_rows
    rows = @pager.sorted
    sides = @suivi.csm? ? [ other_who, who ] : [ who, other_who ]
    xlsx = XlsxWriter.new
    xlsx.sheet("Répartition #{who}", widths: [ 32, 12, 12, 12, 16, 10, 18, 16, 16, 12, 16, 20 ]) do |s|
      s.header([ "Nom", "Rôle", "Statut", "Comptes BO", "Comptes projetés", "Plafond", "Restant à attribuer", "ARR BO (€)",
                 "ARR projeté (€)", "% de l'ARR", "Panier moyen (€)", "Potentiel d'upsell (€)" ])
      formats = [ nil, nil, nil, :int, :int, :int, :int, :eur, :eur, :pct, :eur, :eur ]
      rows.each do |r|
        h = r[:holder]
        status = [ ("Sortant" if h.departing), ("Recrue" if h.recruit?), ("Équipe" if h.team?) ].compact.join(", ")
        s.row([ h.name, h.role, status.presence, r[:real_comptes], r[:comptes], r[:limit], r[:remaining], r[:real_arr].to_f.round(2),
                r[:arr].to_f.round(2), r[:part].to_f / 100, r[:basket]&.to_f&.round(2), r[:upsell].to_f.round(2) ], styles: formats)
      end
      s.row([ "Total", nil, nil, @totals[:real_comptes], @totals[:comptes], @totals[:capacity], @totals[:remaining],
              @totals[:real_arr].to_f.round(2), @totals[:arr].to_f.round(2), rows.any? ? 1.0 : 0.0, @totals[:basket]&.to_f&.round(2),
              @totals[:upsell].to_f.round(2) ], bold: true, styles: formats)
    end
    xlsx.sheet("Comptes par #{who}", widths: [ 28, 40, 14, 14, 14, 28, 24, 24 ]) do |s|
      s.header([ "#{who} projeté", "Compte", "Type", "SIREN", "ARR (€)", "Dans le BO", *sides.map { |side| "#{side} projeté" } ])
      rows.each do |r|
        r[:entries].each do |e|
          bo = if !e.moved? then "Inchangé"
          elsif e.bo_key == PortfolioProjection::NONE then "Nouveau"
          else "Vient de #{@projection.label(e.bo_key)}"
          end
          labels = { who => @projection.label(e.key), other_who => other_labels(e)[:projected] }
          s.row([ r[:holder].name, e.account.name, e.account.kind_label, e.account.siren.presence, e.account.arr.to_f.round(2), bo,
                  *sides.map { |side| labels[side] } ], styles: [ nil, nil, nil, :text, :eur ])
        end
      end
    end
    filename = "repartition-projetee-#{@suivi.csm? ? "csm" : "am"}-#{Date.current.iso8601}.xlsx"
    send_data xlsx.to_s, filename: filename, type: XlsxWriter::MIME
  end

  helper_method :movement_label, :status_label, :who, :other_who, :other_labels, :other_targets

  # Who can be given an account on the other side, from "Répartition projetée".
  def other_targets
    other_projection.assignable_holders
  end

  # The other side: "CSM" on the AM projection, "AM" on the CSM one.
  def other_who
    @suivi.other.label
  end

  # Who follows the account on the other side, in the BO and in that side's projection: { bo:, projected: } - so
  # that an account can be given to someone knowing who already is its AM (or CSM).
  def other_labels(entry)
    other_projection.labels_of(entry.account_key)
  end

  # "AM" or "CSM": who the projection's portfolios belong to, as the page words it.
  def who
    @suivi.label
  end

  # Every movement in the order of the Mouvement filter.
  def movements
    [ "Réattribué", assigned_movement, TEAM_MOVEMENT, removed_movement, "#{who} sortant", "Plus accompagné", TERMINATED_MOVEMENT, NO_MOVEMENT ]
  end

  def assigned_movement
    "Attribué (était sans #{who})"
  end

  def removed_movement
    @suivi.csm? ? "Retiré au CSM" : "Retiré à l'AM"
  end

  def movement_label(entry)
    case entry.key
    when PortfolioProjection::RESERVE
      entry.move ? removed_movement : "#{who} sortant"
    when PortfolioProjection::DROP then "Plus accompagné"
    when PortfolioProjection::TERMINATED then TERMINATED_MOVEMENT
    when /\Ateam:/ then TEAM_MOVEMENT
    else entry.bo_key == PortfolioProjection::NONE ? assigned_movement : "Réattribué"
    end
  end

  # The Mouvement filter's value for any account, including those left as the BO has them.
  def movement_filter_label(entry)
    entry.moved? ? movement_label(entry) : NO_MOVEMENT
  end

  STATUS_LABELS = { applied: "Fait dans le BO", conflict: "Le BO a changé depuis", pending: "À faire dans le BO" }.freeze

  def status_label(entry)
    entry.move ? STATUS_LABELS.fetch(entry.status) : "À faire dans le BO"
  end

  private

  # The other suivi's projection, built on the accounts this one already loaded.
  def other_projection
    @other_projection ||= PortfolioProjection.new(suivi: @suivi.other, active_accounts: @projection.active_accounts)
  end

  def set_suivi
    @suivi = PortfolioSuivi.from_param(params[:suivi])
  end

  def back_path(anchor)
    kept = params.permit(KEPT_PARAMS.map(&:to_sym), KEPT_ARRAY_PARAMS.to_h { |name| [ name, [] ] }).to_h.symbolize_keys
    kept[:equipe_open] = "1" if anchor == "equipe" # the folded "Équipe projetée" comes back open after its own actions
    projection_portefeuille_path(**kept, anchor: anchor)
  end

  def load_rows
    @rows = @projection.rows
    total_arr = @rows.sum { |r| r[:arr] }
    @rows.each { |r| r[:part] = total_arr > 0 ? r[:arr] / total_arr * 100 : 0.0 }
    @over = @rows.select { |r| r[:over] }
    @totals = {
      real_comptes: @rows.sum { |r| r[:real_comptes] }, real_arr: @rows.sum { |r| r[:real_arr] },
      comptes: @rows.sum { |r| r[:comptes] }, arr: total_arr, capacity: @rows.sum { |r| r[:limit].to_i },
      upsell: @rows.sum { |r| r[:upsell] }
    }
    @totals[:basket] = @totals[:comptes] > 0 ? total_arr / @totals[:comptes] : nil
    # Teams have no ceiling: their accounts don't use up the AMs' capacity.
    @totals[:remaining] = @totals[:capacity] - @rows.reject { |r| r[:limit].nil? }.sum { |r| r[:comptes] }
    @totals[:real_remaining] = @rows.sum { |r| r[:real_remaining].to_i }
    @real_tranches = AttributionPortefeuilleController.tranches_arr(@rows.flat_map { |r| r[:real_arrs] })
    @tranches = AttributionPortefeuilleController.tranches_arr(@rows.flat_map { |r| r[:entries].map { |e| e.account.arr.to_f } })
    @reserve = @projection.place_total(PortfolioProjection::RESERVE)
    @dropped = @projection.place_total(PortfolioProjection::DROP)
    @terminated = @projection.place_total(PortfolioProjection::TERMINATED)
    @moved_count = @projection.tracked_entries.count(&:moved?)

    @pager = TablePager.new(@rows, params: params.merge(proj_size: 100), prefix: "proj",
      sort_procs: {
        nom: ->(r) { TablePager.key(r[:holder].name) },
        role: ->(r) { TablePager.key(r[:holder].role) },
        comptes: ->(r) { TablePager.key(r[:comptes]) },
        restant: ->(r) { TablePager.key(r[:remaining]) },
        arr: ->(r) { TablePager.key(r[:arr]) },
        part: ->(r) { TablePager.key(r[:part]) },
        panier: ->(r) { TablePager.key(r[:basket]) },
        upsell_amount: ->(r) { TablePager.key(r[:upsell]) }
      }, default_sort: :comptes, default_dir: "desc")
  end

  def read_comptes_filters
    @pc_q = params[:pc_q].to_s.strip
    @pc_concerned = Array(params[:pc_concerned]).reject(&:blank?)
    @pc_movements = Array(params[:pc_movements]).reject(&:blank?)
    @pc_arr_min = numeric_param(params[:pc_arr_min])
    @pc_arr_max = numeric_param(params[:pc_arr_max])
    @pc_owners = Array(params[:pc_owners]).reject(&:blank?)
    @pc_bo = Array(params[:pc_bo]).reject(&:blank?)
    @pc_modified = params[:pc_modified].present?
    @pc_sm = params[:pc_sm].present?
    @pc_risques = Array(params[:pc_risques]).reject(&:blank?)
    @pc_others = Array(params[:pc_others]).reject(&:blank?)
  end

  def filtered_comptes(projection)
    read_comptes_filters
    rows = projection.tracked_entries
    # Terminated accounts are out of the study: listed only when asked for (Mouvement = Résilié), to undo them.
    unless @pc_movements.include?(TERMINATED_MOVEMENT)
      rows = rows.reject { |e| e.key == PortfolioProjection::TERMINATED }
    end
    # Accounts to reassign aren't counted either: listed only when asked for (AM projeté = À réattribuer, or the
    # Mouvement that put them there), to give them to someone.
    unless @pc_owners.include?(projection.label(PortfolioProjection::RESERVE)) || (@pc_movements & [ removed_movement, "#{who} sortant" ]).any?
      rows = rows.reject { |e| e.key == PortfolioProjection::RESERVE }
    end
    rows = rows.select { |e| e.account.name.to_s.downcase.include?(@pc_q.downcase) } if @pc_q.present?
    # An AM is concerned by an account they hold in the BO or are given in the projection - gained or lost.
    rows = rows.select { |e| (@pc_concerned & [ projection.label(e.bo_key), projection.label(e.key) ]).any? } if @pc_concerned.present?
    rows = rows.select { |e| @pc_movements.include?(movement_filter_label(e)) } if @pc_movements.present?
    rows = rows.select { |e| e.account.arr.to_f >= @pc_arr_min } if @pc_arr_min
    rows = rows.select { |e| e.account.arr.to_f <= @pc_arr_max } if @pc_arr_max
    rows = rows.select { |e| @pc_owners.include?(projection.label(e.key)) } if @pc_owners.present?
    rows = rows.select { |e| @pc_bo.include?(projection.label(e.bo_key)) } if @pc_bo.present?
    rows = rows.select(&:moved?) if @pc_modified
    rows = rows.select { |e| e.account.has_sur_mesure_sante } if @pc_sm
    rows = rows.select { |e| @pc_risques.include?(e.account.risque) } if @pc_risques.present?
    rows = rows.select { |e| @pc_others.include?(other_labels(e)[:projected]) } if @pc_others.present?
    rows
  end

  def load_comptes
    all = @projection.tracked_entries
    @pc_owner_options = all.reject { |e| e.key == PortfolioProjection::TERMINATED }.map { |e| @projection.label(e.key) }.uniq.sort
    @pc_bo_options = all.map { |e| @projection.label(e.bo_key) }.uniq.sort
    # People only (holders on either side), without the reserve / dropped / unassigned places.
    @pc_concerned_options = all.flat_map { |e| [ e.bo_key, e.key ] }.uniq
      .reject { |key| PortfolioProjection::PLACE_KEYS.include?(key) }.map { |key| @projection.label(key) }.uniq.sort
    @pc_movement_options = movements
    @pc_other_options = all.map { |e| other_labels(e)[:projected] }.uniq.sort
    rows = filtered_comptes(@projection)
    @pc_total = { count: rows.size, arr: rows.sum { |e| e.account.arr.to_f } }
    @pc_pager = TablePager.new(rows, params: params.reverse_merge("pc_size" => 10), prefix: "pc",
      sort_procs: {
        nom: ->(e) { TablePager.key(e.account.name) },
        am: ->(e) { TablePager.key(@projection.label(e.key)) },
        bo: ->(e) { TablePager.key(@projection.label(e.bo_key)) },
        autre: ->(e) { TablePager.key(other_labels(e)[:projected]) },
        arr: ->(e) { TablePager.key(e.account.arr.to_f) }
      }, default_sort: :arr, default_dir: "desc")
    @targets = @projection.assignable_holders
  end

  def filtered_sans_am(projection)
    @ps_q = params[:ps_q].to_s.strip
    @ps_sm = params[:ps_sm].present?
    @ps_risques = Array(params[:ps_risques]).reject(&:blank?)
    @ps_others = Array(params[:ps_others]).reject(&:blank?)
    rows = projection.sans_am_entries
    rows = rows.select { |e| e.account.name.to_s.downcase.include?(@ps_q.downcase) } if @ps_q.present?
    rows = rows.select { |e| e.account.has_sur_mesure_sante } if @ps_sm
    rows = rows.select { |e| @ps_risques.include?(e.account.risque) } if @ps_risques.present?
    rows = rows.select { |e| @ps_others.include?(other_labels(e)[:projected]) } if @ps_others.present?
    rows
  end

  def load_sans_am
    @ps_other_options = @projection.sans_am_entries.map { |e| other_labels(e)[:projected] }.uniq.sort
    rows = filtered_sans_am(@projection)
    @ps_total = { count: rows.size, arr: rows.sum { |e| e.account.arr.to_f } }
    @ps_pager = TablePager.new(rows, params: params.reverse_merge("ps_size" => 10), prefix: "ps",
      sort_procs: {
        nom: ->(e) { TablePager.key(e.account.name) },
        autre: ->(e) { TablePager.key(other_labels(e)[:projected]) },
        arr: ->(e) { TablePager.key(e.account.arr.to_f) }
      }, default_sort: :arr, default_dir: "desc")
    @sans_am_targets = @projection.assignable_holders(recruits: false)
  end
end
