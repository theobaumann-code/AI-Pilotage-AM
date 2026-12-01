require "application_system_test_case"

# Ticking "A résilier" (an inline edit answered by turbo_streams) must leave the page where it was, even when the
# browser jumps to the top while the row is morphed - simulated here by forcing that jump during the stream render.
class InlineEditScrollTest < ApplicationSystemTestCase
  setup do
    @admin = User.create!(email: "scroll-admin@example.com", name: "Scroll Admin", admin: true, active: true)
    40.times do |i|
      company = Company.create!(name: "Client #{format('%02d', i)}", user: @admin)
      ProduitDeal.create!(company: company, produit: "Mutuelle", college: "Cadre", assureur: "AXA", arr: 1000, taux: 0,
        statut_renouvellement: "En cours", identifiant: "scroll-#{i}")
    end
  end

  [ :portfolio_path, :pilotage_path ].each do |page|
    test "ticking A résilier keeps the scroll position on #{page}" do
      sign_in @admin
      visit send(page)
      boxes = all("input[type=checkbox][name='deal[a_resilier]']", minimum: 10)
      execute_script(<<~JS, boxes[-3].native)
        const box = arguments[0];
        window.scrollTo({ top: box.getBoundingClientRect().top + window.scrollY - 300, behavior: "instant" });
        document.addEventListener("turbo:before-stream-render", (event) => {
          const render = event.detail.render;
          event.detail.render = async (element) => { window.scrollTo({ top: 0, behavior: "instant" }); await render(element); };
        });
      JS
      before = evaluate_script("window.scrollY")
      assert_operator before, :>, 500

      execute_script("arguments[0].click()", boxes[-3].native)
      assert_selector "input[type=checkbox][name='deal[a_resilier]'][checked]"
      assert_in_delta before, evaluate_script("window.scrollY"), 5
      assert_equal 1, ProduitDeal.where(a_resilier: true).count
    end
  end
end
