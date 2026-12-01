module ApplicationHelper
  NUMERIC_SORT_FIELDS = %i[
    arr_compte count arr_at_risk max_risque arr_initial churned upsold renewed_arr arr_final nrr
    arr taux risque_churn final_arr nombre_salaries upsell_amount probabilite_signature
    projection avg_increase_pct evolution_pct annee arr_renouvele other_impact comptes restant panier part
  ].freeze
  RENEWAL_STATUT_CLASS = {
    "Augmenté" => "statut-signed",
    "Augmentation particulière" => "statut-signed",
    "En cours" => "statut-inprogress",
    "Nouveau contrat" => "statut-newcontract",
    "Churné" => "statut-lost",
    # Deliberately not "statut-lost" (red) - this churn isn't counted against the AM (see
    # ProduitDeal::CHURNED_SUBI), so it gets the same neutral treatment as "not started" instead.
    "Churné (subi)" => "statut-notstarted"
  }.freeze

  SIGNATURE_STATUT_CLASS = {
    "Signé" => "statut-signed-strong",
    "Signé Sales" => "statut-signed-strong",
    "Go Client" => "statut-go",
    "En cours" => "statut-inprogress",
    "Perdu" => "statut-lost",
    "Non démarré" => "statut-notstarted"
  }.freeze

  # The sidebar's rubrics, grouped as in SideCare's AppShell. Each item: its label, its path, and the paths that
  # mark it as the current page (by default, its own). Access rules: "Mon portefeuille" is hidden from read-only
  # users, the Administration group is for privileged users only.
  NavItem = Struct.new(:label, :path, :active_paths, keyword_init: true)

  def app_nav_groups
    @app_nav_groups ||= begin
      item = ->(label, path, active_paths = [ path ]) { NavItem.new(label: label, path: path, active_paths: active_paths) }
      renouvellement = []
      renouvellement << item.call("Mon portefeuille", portfolio_path) unless current_user.read_only?
      renouvellement << item.call("Vue globale", pilotage_path)
      # Temporary rubric, to be removed with BiPendingTermination.
      renouvellement << item.call("Démarches de renouvellement", resiliations_en_attente_path)
      renouvellement << item.call("Autres statistiques", autres_statistiques_path)
      renouvellement << item.call("Historique", historique_path)
      groups = [
        [ "Renouvellement", renouvellement ],
        # "Attribution des onboarding" is open to everyone, read-only: only administrators assign, exclude, reinstate or
        # re-read the sources there.
        [ "Onboarding", [
          item.call("Onboarding en cours", onboarding_en_cours_path),
          item.call("Attribution des onboarding", pipeline_sales_pro_path, [ pipeline_sales_pro_path, arr_et_primes_path, capacite_onboarding_path ]),
          item.call("Coordination du paramétrage", coordination_parametrage_path)
        ] ]
      ]
      if current_user.privileged?
        groups << [ "Administration", [
          item.call("Attribution de portefeuille", attribution_portefeuille_path, [ attribution_portefeuille_path, projection_portefeuille_path ]),
          item.call("Gestion des droits", gestion_droits_path)
        ] ]
      end
      groups
    end
  end

  def app_nav_active?(nav_item)
    nav_item.active_paths.any? { |p| current_page?(p) }
  end

  # The mobile menu button names the current rubric.
  def app_nav_active_label
    app_nav_groups.flat_map(&:last).find { |i| app_nav_active?(i) }&.label || "Pilotage AM"
  end

  # A link of the sidebar, marked as the current page (aria-current) when one of its active paths is shown.
  def app_nav_link(nav_item)
    active = app_nav_active?(nav_item)
    link_to nav_item.label, nav_item.path, class: "sc-nav-link app-nav-link#{" active" if active}", aria: { current: ("page" if active) }
  end

  # Initials of the signed-in person for the header's round avatar ("Jeanne Martin" -> "JM").
  def user_initials(user)
    initials = user.name.to_s.split(/\s+/).first(2).map { |part| part[0] }.join.upcase
    initials.presence || "SC"
  end

  # SideCare page header: eyebrow (the nav group), H1 (the nav label) and one sentence. An optional block goes to
  # the right of the title (page filters or actions).
  def page_header(eyebrow:, title:, lede: nil, &block)
    aside = capture(&block) if block
    tag.header(class: "ui-page-header") do
      text = safe_join([ tag.p(eyebrow, class: "ui-eyebrow"), tag.h1(title, class: "ui-page-title"),
        (tag.p(lede, class: "ui-lede") if lede.present?) ].compact)
      safe_join([ tag.div(text), aside ].compact)
    end
  end

  # Whole euros, French style: "4 800 €".
  def whole_euros(amount)
    number_to_currency(amount, unit: "€", format: "%n %u", delimiter: " ", precision: 0)
  end

  # A signed amount as the plain number an admin would type back ("3000", "-3000", "-3000.5").
  def impact_amount_value(amount)
    amount.to_d == amount.to_d.to_i ? amount.to_d.to_i : amount.to_d.to_f
  end

  def renewal_statut_class(statut)
    RENEWAL_STATUT_CLASS[statut]
  end

  # Row background for a produit deal or a HistoriqueQuery::Row - both respond to #churned?/#churn_subi?.
  def churn_row_class(record)
    return "churn-subi" if record.churn_subi?
    "churn-yes" if record.churned?
  end

  def signature_statut_class(statut)
    SIGNATURE_STATUT_CLASS[statut]
  end

  ROLE_BADGE_CLASS = { kam_junior: "kam", kam: "kam", kam_senior: "kam", am_small: "warn", am_mid: "warn", am_senior: "warn", tl_am: "tl", tl_csm: "tl", head_csm: "tl", csm: "tl", user_care_expert: "tl" }.freeze
  ACCESS_BADGE_CLASS = { User::ACCESS_ADMIN => "ok", User::ACCESS_USER => "", User::ACCESS_READER => "reader" }.freeze

  def role_badge_class(user)
    ROLE_BADGE_CLASS.fetch(user.role, "reader")
  end

  def access_badge_class(user)
    ACCESS_BADGE_CLASS[user.access]
  end

  # Beside a BI account signed but still onboarding (BiAccount#onboarding?); nothing for any other.
  def onboarding_badge(account)
    return unless account.onboarding?

    tag.span("En onboarding", class: "badge warn", style: "margin-left:6px;",
             title: "Client signé, contrats pas encore pris en charge par les ops : ARR estimé")
  end

  # The "Rôle" selector of Gestion des droits: every organisation role, plus "Sans rôle" (blank).
  def role_options
    User::POSTES + [ [ User::NO_ROLE_LABEL, "" ] ]
  end

  # Builds a query string for a sort/pagination link that preserves every other param currently on the
  # page (the other two tables' filters/sort/page, the AM selector...) while overriding just the ones
  # this particular link is changing.
  def table_query(overrides)
    request.query_parameters.merge(overrides.transform_keys(&:to_s))
  end

  # Vue globale's Équipe / AM filters of the summary cards, to put on an inline-edit form's URL: the response
  # refreshes those cards, and must compute them for the same filters as the page (see DealsController).
  def summary_filter_params
    params.permit(summary_ams: [], summary_roles: []).to_h.symbolize_keys
  end

  # For a page whose reloads keep it where it was (turbo_refreshes_with scroll: :preserve, which only covers
  # "replace" visits to the same page): its tables' sorts, pages and page sizes become such visits too, instead of
  # ordinary ones that send the page back to the top.
  def keep_scroll_on_table_reloads
    turbo_refreshes_with method: :replace, scroll: :preserve
    @table_reload_action = "replace"
  end

  def table_reload_data
    { turbo_action: @table_reload_action } if @table_reload_action
  end

  def table_query_path(overrides)
    "#{request.path}?#{table_query(overrides).to_query}"
  end

  # Hidden fields replaying every current query param except the ones listed - used inside a table's own
  # search/filter/page-size <form> so submitting it doesn't wipe out the other two tables' state (or the
  # AM selector), while still letting this form's own visible fields override this table's params.
  def preserved_query_fields(*exclude_keys)
    exclude = exclude_keys.map(&:to_s)
    kept = request.query_parameters.reject { |k, _| exclude.include?(k.to_s) }
    # A multi-value param (a checklist filter) must come back as name[] once per value - handing the array
    # to a single hidden field would fuse the values into one space-separated string ("AM A AM B").
    safe_join(kept.flat_map do |k, v|
      v.is_a?(Array) ? v.map { |item| hidden_field_tag("#{k}[]", item, id: nil) } : [ hidden_field_tag(k, v, id: nil) ]
    end)
  end

  # One sortable <th> for a TablePager-backed table: clicking it re-sorts by `field` (flipping direction
  # if already sorted by it), everything else on the page stays put. The sort icon (design system's
  # TableHeading + Link pattern: a right-hand action icon, Font Awesome regular to stay visually secondary)
  # only appears once actually sorted by this column - it's an active-state indicator, not decoration.
  def sortable_th(pager, field, label, col_class: nil)
    classes = [ "sortable", col_class, ("numeric" if NUMERIC_SORT_FIELDS.include?(field)) ].compact.join(" ")
    path = table_query_path(pager.sort_param => field, pager.dir_param => pager.next_dir(field))
    arrow = if pager.sorted_by?(field)
      content_tag(:i, "", class: "fa-regular #{pager.sort_dir == "asc" ? "fa-arrow-up-short-wide" : "fa-arrow-down-wide-short"} sort-arrow")
    end
    content_tag(:th, class: classes, scope: "col") do
      link_to(path, data: table_reload_data) { safe_join([ label, arrow ]) }
    end
  end

  def pagination_controls(pager)
    content_tag(:div, class: "pagination-bar") do
      safe_join([
        link_to("‹ Précédent", table_query_path(pager.page_param => pager.page - 1),
          class: "ui-button-secondary ui-button-sm page-btn#{" disabled" if pager.page <= 1}", data: table_reload_data),
        content_tag(:span, "Page #{pager.page} / #{pager.total_pages} (#{pluralize(pager.total_count, "résultat")})", class: "page-info"),
        link_to("Suivant ›", table_query_path(pager.page_param => pager.page + 1),
          class: "ui-button-secondary ui-button-sm page-btn#{" disabled" if pager.page >= pager.total_pages}", data: table_reload_data)
      ])
    end
  end

  # Auto-submits the enclosing form shortly after the user stops typing, so a table's search box filters
  # live (inside its turbo-frame) without waiting for Enter or a button click.
  def live_search_field(name, value, placeholder: "Rechercher une entreprise…", **options)
    search_field_tag(name, value, placeholder: placeholder, class: "ui-control table-search", "aria-label": placeholder.delete_suffix("…"),
      oninput: "clearTimeout(this._debounce); this._debounce = setTimeout(() => this.form.requestSubmit(), 350);", **options)
  end

  def page_size_select(pager)
    form_with url: request.path, method: :get, data: table_reload_data do
      safe_join([
        preserved_query_fields(pager.size_param, pager.page_param),
        content_tag(:label, class: "page-size-label") {
          safe_join([ "Lignes par page :",
            select_tag(pager.size_param, options_for_select(TablePager::PAGE_SIZES, pager.page_size), onchange: "this.form.requestSubmit()") ])
        }
      ])
    end
  end

  # Sensitive inline-edit fields (contract ARR, external ID…) start locked (grayed, read-only) so a stray
  # click, scroll-wheel-over-number-input, or drag can't silently change them - a click unlocks the field,
  # and the actual change still requires confirming, with an easy revert on cancel.
  def locked_field_attrs(confirm_message)
    {
      class: "field-locked",
      readonly: true,
      onclick: "if(this.readOnly){this.readOnly=false;this.classList.remove('field-locked');this.select&&this.select();}",
      onchange: "if(confirm(#{confirm_message.to_json})){this.form.requestSubmit();}else{this.value=this.defaultValue;this.readOnly=true;this.classList.add('field-locked');}"
    }
  end
end
