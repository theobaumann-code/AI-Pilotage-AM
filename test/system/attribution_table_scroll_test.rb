require "application_system_test_case"

# Sorting, filtering or paging any table of "Attribution portefeuille" - données BI, Projection and données brutes -
# must leave the page where it was instead of sending it back to the top.
class AttributionTableScrollTest < ApplicationSystemTestCase
  setup do
    @admin = User.create!(email: "table-scroll-admin@example.com", name: "Table Scroll Admin", admin: true, active: true)
    alice = User.create!(email: "alice-table@sidecare.com", name: "Alice", active: true)
    User.create!(email: "bob-table@sidecare.com", name: "Bob", active: true)
    40.times do |i|
      BiAccount.create!(kind: "set", bi_id: i + 1, name: "Compte #{format('%02d', i)}", contracts_count: 1, synced_at: Time.current,
        am_email: "alice-table@sidecare.com", arr: 3000 + i, has_sante: true, has_standard_sante: true)
      BiAccount.create!(kind: "set", bi_id: i + 1001, name: "Libre #{format('%02d', i)}", contracts_count: 1, synced_at: Time.current,
        arr: 9000 + i, has_sante: true, has_standard_sante: true)
      company = Company.create!(name: "Client #{format('%02d', i)}", user: alice)
      ProduitDeal.create!(company: company, produit: "Mutuelle", college: "Cadre", assureur: "AXA", arr: 1000, taux: 0,
        statut_renouvellement: "En cours", identifiant: "table-scroll-#{i}")
    end
  end

  BI = [ :attribution_portefeuille_path, {} ].freeze
  BRUT = [ :attribution_portefeuille_path, { vue: "brut" } ].freeze
  PROJECTION = [ :projection_portefeuille_path, {} ].freeze

  # [page, table that gets re-rendered, control clicked in it (a link's text or a CSS selector)]
  CASES = {
    "BI · répartition : tri" => [ BI, "table.attribution-table", { link: "Comptes" } ],
    "BI · comptes suivis : tri" => [ BI, "#ent-table-frame table", { link: "AM" } ],
    "BI · comptes suivis : filtre risque" => [ BI, "#ent-table-frame table", { box: "input[name='ent_risques[]'][value='Santé']" } ],
    "BI · comptes suivis : page suivante" => [ BI, "#ent-table-frame table", { link: "Suivant ›" } ],
    "BI · comptes suivis : lignes par page" => [ BI, "#ent-table-frame table", { size: "#ent-table-frame select" } ],
    "BI · comptes sans AM : tri" => [ BI, "#sam-table-frame table", { link: "Type" } ],
    "BI · comptes sans AM : page suivante" => [ BI, "#sam-table-frame table", { link: "Suivant ›" } ],
    "Brut · répartition : tri" => [ BRUT, "table.attribution-table", { link: "Comptes" } ],
    "Brut · entreprises : tri" => [ BRUT, "#ent-table-frame table", { link: "AM" } ],
    "Brut · entreprises : filtre AM" => [ BRUT, "#ent-table-frame table", { box: "input[name='ent_ams[]'][value='Alice']" } ],
    "Projection · répartition : tri" => [ PROJECTION, "#repartition table", { link: "Comptes projetés" } ],
    "Projection · comptes : tri" => [ PROJECTION, "#comptes table", { link: "AM dans le BO" } ],
    "Projection · comptes : page suivante" => [ PROJECTION, "#comptes table", { link: "Suivant ›" } ],
    "Projection · comptes : lignes par page" => [ PROJECTION, "#comptes table", { size: "#comptes select[name$=size]" } ]
  }.freeze

  CASES.each do |name, ((path, params), table, control)|
    test "#{name} keeps the scroll position" do
      sign_in @admin
      visit send(path, **params)
      section = find(table).ancestor(".section-card", match: :first)
      element = case control
      in { link: } then section.find_link(link, exact_text: true)
      in { box: } then section.find(box, visible: :all)
      in { size: } then find(size)
      end

      execute_script(<<~JS, find(table).native)
        window.scrollTo({ top: arguments[0].getBoundingClientRect().top + window.scrollY - 150, behavior: "instant" });
        arguments[0].dataset.stale = "1";
      JS
      before = evaluate_script("window.scrollY")
      assert_operator before, :>, 100

      if control[:size]
        execute_script("arguments[0].value = '20'; arguments[0].dispatchEvent(new Event('change', { bubbles: true }))", element.native)
      elsif control[:box]
        # Ticking a box leaves its menu open: the filter applies with its "Appliquer" button.
        execute_script("arguments[0].click(); arguments[0].closest('details').querySelector('.checklist-filter-apply').click()", element.native)
      else
        execute_script("arguments[0].click()", element.native)
      end
      assert_no_selector "#{table}[data-stale]"
      sleep 1 # The page scrolls smoothly: a jump back to the top takes a moment to show.
      assert_in_delta before, evaluate_script("window.scrollY"), 5
    end
  end
end
