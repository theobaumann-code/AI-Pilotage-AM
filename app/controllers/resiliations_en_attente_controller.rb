# Temporary "Suivi des résiliations" rubric, to be removed with BiPendingTermination: every produit flagged
# "A résilier" or renewed as a "Nouveau contrat", and every upsell signed or in progress, with the 2026 BO termination
# that counts on the same company, risk and collège - the risk alone for an upsell
# (BiPendingTermination.matches_for: a signed one first) and its status, the BI snapshot overlaid live
# from the BO (PendingTerminationsLive). A signed termination means the produit is already terminated, whatever other
# letter is still in progress; with no termination, or only a canceled one, its expected letter is missing.
# Open to every user: administrators, KAMs and lecteurs see every AM's produits, an AM only their own (an upsell sits
# with its own AM); the BI import stays with the administrators (the MCP connection too, see
# SidecareMcpConnectionsController). Lecteurs only read: ApplicationController refuses their refresh and exclusions.
# A produit set aside by hand (TerminationExclusion: its letter sits on another BO company, say) stays listed as
# excluded, out of the letter counts, until it is reinstated. One can also be forced as signed and sent to the insurer
# (its letter went through outside what the BO shows): it then counts as already terminated, whatever the BO says.
# Each company with a "Nouveau contrat" also has its set-up followed on a Kanban (NewContractOnboarding), one card per
# company from the sales file to the onboarding, moved by its AM or a manager.
class ResiliationsEnAttenteController < ApplicationController
  NONE = "Aucune résiliation 2026 en cours".freeze
  LETTER_MISSING = "Lettre attendue manquante".freeze
  LETTER_EDITED = "Lettre éditée".freeze
  LETTER_SIGNED = "Déjà résilié".freeze
  LETTER_EXCLUDED = "Exclu".freeze
  DEFAULT_LETTRES = [ LETTER_SIGNED, LETTER_EDITED, LETTER_MISSING ].freeze
  # The status a produit forced by hand takes, whatever the BO shows: already terminated.
  FORCED_STATUT = BiPendingTermination::STATUS_LABELS.fetch("termination_signed_sent_to_insurer")
  # The statuses still to act on, shown until the Statut filter is touched: the letters not signed yet, and the
  # produits with none (no termination, or a canceled one).
  DEFAULT_STATUTS = [ "En attente de signature", "En préparation", "Initiée", NONE, "Annulée" ].freeze
  # An upsell replaces the client's current contract once it is signed or on its way (En cours, Go Client): its letter
  # is then expected.
  UPSELL_STATUTS = [ "En cours", UpsellDeal::GO_CLIENT, *UpsellDeal::STATUTS_SIGNES ].freeze
  # The kind of follow-up: a produit to renew ("A résilier" or "Nouveau contrat") or an upsell.
  TYPE_RENEWAL = "Renouvellement".freeze
  TYPE_UPSELL = "Upsell".freeze

  before_action :require_admin!, only: [ :sync, :transition ]
  before_action :set_followed_deal, only: [ :exclude, :reinstate ]

  # Every deal the rubric follows, whoever its AM: also exported to OSP tools' "Suivi des deals"
  # (Internal::RenewalUpliftsController, include_terminations) so both list the same produits.
  def self.followed_deals
    ProduitDeal.includes(company: { user: :transition_user })
      .where("deals.a_resilier OR deals.statut_renouvellement = ?", "Nouveau contrat").to_a +
      UpsellDeal.includes({ user: :transition_user }, company: { user: :transition_user }).where(statut_signature: UPSELL_STATUTS).to_a
  end

  def show
    @last_synced_at = AppSetting.instance.pending_terminations_synced_at || BiPendingTermination.last_synced_at
    @live = PendingTerminationsLive.new.read
    deals = self.class.followed_deals
    @every_am = sees_every_am?
    # An AM also follows the cards of the AMs who named them transition AM (User#handles?).
    deals = deals.select { |d| current_user.handles?(d.effective_user) } unless @every_am
    matches = BiPendingTermination.matches_for(deals, @live.rows)
    latest = matches.transform_values(&:first)
    # The client's BO page (its name links to it): the user pro or company set of that name, otherwise the company
    # set - or user pro - its termination sits on.
    companies = BiPendingTermination.bo_companies_for(deals, @live.rows)
    exclusions = TerminationExclusion.includes(:user).where(deal_id: deals.map(&:id)).index_by(&:deal_id)
    all = deals.map do |d|
      t = latest[d.id]
      company = companies[d.id] || (t && (t.account_kind == "set" ? [ "set", t.account_bi_id ] : [ "user_pro", t.user_pro_id ]))
      x = exclusions[d.id]
      { deal: d, termination: t, others: matches[d.id].drop(1), bo_company: company,
        exclusion: (x unless x&.forced_signed?), forced: (x if x&.forced_signed?) }
    end
    @all_total = totals(all)

    @q = params[:q].to_s.strip
    @roles = Array(params[:roles]).reject(&:blank?)
    @ams = Array(params[:ams]).reject(&:blank?)
    @types = Array(params[:types]).reject(&:blank?)
    @risques = Array(params[:risques]).reject(&:blank?)
    # Same for Statut (see DEFAULT_STATUTS).
    @statuts = params.key?(:statuts) ? Array(params[:statuts]).reject(&:blank?) : DEFAULT_STATUTS
    # Until the Lettre filter is touched, the produits excluded by hand are left out: they need no more follow-up.
    # The table's form always sends lettres[] (blank when nothing is checked), so emptying it shows them all again.
    @lettres = params.key?(:lettres) ? Array(params[:lettres]).reject(&:blank?) : DEFAULT_LETTRES
    @role_options = [ "AM", "KAM", User::NO_ROLE_LABEL ]
    # A transition AM is listed too: picking them shows their own cards and those they took over.
    @am_options = all.flat_map { |r| am_names(r[:deal]) }.uniq.sort
    @type_options = [ TYPE_RENEWAL, TYPE_UPSELL ]
    # The administrators name a transition AM for an AM who left: every AM with a card on the page can get one.
    if current_user.privileged?
      @transition_owners = all.map { |r| r[:deal].effective_user }.uniq.sort_by(&:name)
      @transition_candidates = User.assignable.order(:name).to_a
    end
    @risque_options = all.map { |r| r[:deal].produit }.uniq.sort
    # The default statuses stay listed, checked, even when no produit has them today.
    @statut_options = (all.map { |r| statut(r) } | DEFAULT_STATUTS).sort
    @lettre_options = [ LETTER_SIGNED, LETTER_EDITED, LETTER_MISSING, LETTER_EXCLUDED ]

    rows = all
    if @q.present?
      needle = @q.downcase
      rows = rows.select { |r| [ r[:deal].company.name, r[:termination]&.name ].any? { |s| s.to_s.downcase.include?(needle) } }
    end
    # Équipe as in Vue globale: the AM's team (the team leads sit with the AMs).
    rows = rows.select { |r| @roles.include?(r[:deal].effective_user.team_label) } if @roles.present?
    rows = rows.select { |r| (@ams & am_names(r[:deal])).any? } if @ams.present?
    rows = rows.select { |r| @types.include?(type(r)) } if @types.present?
    rows = rows.select { |r| @risques.include?(r[:deal].produit) } if @risques.present?
    # The Kanban keeps the search, team, AM and risk filters; the others are about the letter. One card per company
    # with at least one "Nouveau contrat" left by those filters, listing them.
    new_contracts = rows.map { |r| r[:deal] }.select { |d| new_contract?(d) }.group_by(&:company)
    steps = NewContractOnboarding.includes(:user).where(company_id: new_contracts.keys.map(&:id)).index_by(&:company_id)
    @onboarding = new_contracts
      .map { |company, produits| { company: company, produits: produits, onboarding: steps[company.id] } }
      .sort_by { |c| TablePager.key(c[:company].name) }
      .group_by { |c| c[:onboarding]&.step || NewContractOnboarding::STEPS.first }
    rows = rows.select { |r| @statuts.include?(statut(r)) } if @statuts.present?
    rows = rows.select { |r| @lettres.include?(lettre(r)) } if @lettres.present?
    @total = totals(rows)

    @pager = TablePager.new(rows, params: params.reverse_merge("rs_size" => 50), prefix: "rs",
      sort_procs: {
        client: ->(r) { TablePager.key(r[:deal].company.name) },
        am: ->(r) { TablePager.key(r[:deal].effective_user.name) },
        risque: ->(r) { TablePager.key(r[:deal].produit) },
        college: ->(r) { TablePager.key(r[:deal].is_a?(UpsellDeal) ? nil : r[:deal].college) },
        statut: ->(r) { TablePager.key(statut(r)) },
        cree_le: ->(r) { TablePager.key(r[:termination]&.created_on) },
        date_effet: ->(r) { TablePager.key(r[:termination]&.termination_date) }
      }, default_sort: :client, default_dir: "asc")
  end

  # Names (or, blank, takes off) the transition AM who follows an AM's cards here, the companies keeping their AM -
  # and so the NRR staying with them.
  def transition
    user = User.find_by(id: params[:user_id])
    return redirect_back_or_to(resiliations_en_attente_path, alert: "Utilisateur introuvable.") unless user

    if user.update(transition_user_id: params[:transition_user_id].presence)
      notice = if user.transition_user
        "Les cartes de #{user.name} sont confiées à #{user.transition_user.name}."
      else
        "#{user.name} n'a plus d'AM de transition."
      end
      redirect_back_or_to resiliations_en_attente_path, notice: notice
    else
      redirect_back_or_to resiliations_en_attente_path, alert: user.errors.full_messages.to_sentence
    end
  end

  # Both go back to the page with its filters.
  def sync
    count = BiPendingTerminationSync.sync!
    redirect_back_or_to resiliations_en_attente_path, notice: "Données BI synchronisées : #{count} résiliations 2026."
  rescue BigQueryClient::QueryError => error
    redirect_back_or_to resiliations_en_attente_path, alert: "Synchronisation BI impossible : #{error.message}"
  end

  def refresh
    live = PendingTerminationsLive.new.read(force: true)
    message = if live.error
      { alert: live.error }
    elsif live.connected
      { notice: "Statuts des résiliations actualisés depuis le BO SideCare." }
    else
      { alert: "Connectez MCP SideCare pour actualiser les statuts en direct." }
    end
    redirect_back_or_to resiliations_en_attente_path, **message
  end

  # Excludes the produit, or with kind=signed forces its status to signed and sent to the insurer. Doing it again only
  # updates the reason (and the kind).
  def exclude
    deal = @deal
    exclusion = TerminationExclusion.find_or_initialize_by(deal: deal)
    kind = params[:kind] == TerminationExclusion::FORCED_SIGNED ? TerminationExclusion::FORCED_SIGNED : TerminationExclusion::EXCLUDED
    if exclusion.update(reason: params[:reason].to_s, user: current_user, kind: kind)
      done = exclusion.forced_signed? ? "forcé « #{FORCED_STATUT} »" : "exclu du suivi"
      redirect_back_or_to resiliations_en_attente_path, notice: "#{[ deal.company.name, deal.produit, deal.college ].compact.join(" - ")} #{done}."
    else
      redirect_back_or_to resiliations_en_attente_path, alert: exclusion.errors.full_messages.to_sentence
    end
  end

  def reinstate
    deal = @deal
    forced = TerminationExclusion.where(deal: deal, kind: TerminationExclusion::FORCED_SIGNED).exists?
    TerminationExclusion.where(deal: deal).delete_all
    done = forced ? "rendu à son statut BO" : "réintégré au suivi"
    redirect_back_or_to resiliations_en_attente_path, notice: "#{[ deal.company.name, deal.produit, deal.college ].compact.join(" - ")} #{done}."
  end

  # Moves a company's new contracts to another step of their set-up: a card dropped on another column, in JSON (the
  # page staying as it is).
  def onboarding_step
    company = onboarding_company or return

    onboarding = NewContractOnboarding.find_or_initialize_by(company: company)
    if onboarding.update(step: params[:step].to_s, user: current_user)
      respond_to do |format|
        format.json { head :no_content }
        format.any do
          redirect_back_or_to resiliations_en_attente_path, notice: "#{company.name} : #{onboarding.step}."
        end
      end
    else
      respond_to do |format|
        format.json { render json: { error: onboarding.errors.full_messages.to_sentence }, status: :unprocessable_entity }
        format.any { redirect_back_or_to resiliations_en_attente_path, alert: onboarding.errors.full_messages.to_sentence }
      end
    end
  end

  # Sets the day the renewal mail was sent to the client ("Date envoi mail"), or takes it off (blank). It is the card's
  # date in "Coordination du paramétrage", as an onboarding's Date rdv.
  def onboarding_mail_date
    company = onboarding_company or return
    raw = params[:mail_sent_on].to_s.strip
    date = raw.presence && (Date.iso8601(raw) rescue nil)
    return redirect_back_or_to(resiliations_en_attente_path, alert: "Date d'envoi du mail invalide.") if raw.present? && date.nil?

    onboarding = NewContractOnboarding.find_or_initialize_by(company: company) { |o| o.step = NewContractOnboarding::STEPS.first }
    if onboarding.update(mail_sent_on: date)
      notice = date ? "#{company.name} : mail envoyé le #{l(date, format: "%d/%m/%Y")}." : "#{company.name} n'a plus de date d'envoi du mail."
      redirect_back_or_to resiliations_en_attente_path, notice: notice
    else
      redirect_back_or_to resiliations_en_attente_path, alert: onboarding.errors.full_messages.to_sentence
    end
  end

  private

  # The company of a new-contracts card, or nil once redirected: a produit's AM is always its company's, so an AM only
  # changes their own companies; and it must still have a "Nouveau contrat".
  def onboarding_company
    company = Company.find_by(id: params[:company_id])
    unless company && (sees_every_am? || current_user.handles?(company.user))
      redirect_back_or_to(resiliations_en_attente_path, alert: "Élément introuvable.")
      return
    end
    unless company.produit_deals.exists?(statut_renouvellement: "Nouveau contrat")
      redirect_back_or_to(resiliations_en_attente_path, alert: "Cette entreprise n'a aucun nouveau contrat.")
      return
    end
    company
  end

  def sees_every_am?
    current_user.privileged? || current_user.read_only?
  end

  # A deal of the page: for an AM, one of their own.
  def set_followed_deal
    @deal = Deal.find(params[:deal_id])
    raise ActiveRecord::RecordNotFound unless sees_every_am? || current_user.handles?(@deal.effective_user)
  rescue ActiveRecord::RecordNotFound
    redirect_back_or_to resiliations_en_attente_path, alert: "Élément introuvable."
  end

  # The deal's AM, and their transition AM if they have one.
  def am_names(deal)
    [ deal.effective_user.name, deal.effective_user.transition_user&.name ].compact
  end

  def new_contract?(deal)
    deal.is_a?(ProduitDeal) && deal.statut_renouvellement == "Nouveau contrat"
  end

  def type(row)
    row[:deal].is_a?(UpsellDeal) ? TYPE_UPSELL : TYPE_RENEWAL
  end

  def statut(row)
    return FORCED_STATUT if row[:forced]
    row[:termination]&.status_label || NONE
  end

  def letter_missing?(row)
    row[:termination].nil? || row[:termination].canceled?
  end

  def lettre(row)
    if row[:exclusion] then LETTER_EXCLUDED
    elsif row[:forced] then LETTER_SIGNED
    elsif letter_missing?(row) then LETTER_MISSING
    elsif row[:termination].signed? then LETTER_SIGNED
    else LETTER_EDITED
    end
  end

  # with_letter: edited, not signed yet. An excluded produit counts in none of the letter states.
  def totals(rows)
    counts = rows.map { |r| lettre(r) }.tally
    { count: rows.size, signed: counts.fetch(LETTER_SIGNED, 0), with_letter: counts.fetch(LETTER_EDITED, 0),
      missing_letter: counts.fetch(LETTER_MISSING, 0), excluded: counts.fetch(LETTER_EXCLUDED, 0) }
  end
end
