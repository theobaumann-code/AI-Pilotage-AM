require "application_system_test_case"

# "Projection portefeuille" reloads the whole page on every filter and bulk action: the page must stay where it was.
class ProjectionScrollTest < ApplicationSystemTestCase
  setup do
    @admin = User.create!(email: "proj-scroll-admin@example.com", name: "Proj Scroll Admin", admin: true, active: true)
    User.create!(email: "alice-scroll@sidecare.com", name: "Alice", active: true)
    User.create!(email: "bob-scroll@sidecare.com", name: "Bob", active: true)
    40.times do |i|
      BiAccount.create!(kind: "set", bi_id: i + 1, name: "Compte #{format('%02d', i)}", contracts_count: 1, synced_at: Time.current,
        am_email: "alice-scroll@sidecare.com", arr: 1000 + i, has_sante: true)
    end
  end

  def scroll_to_and_measure(element)
    execute_script(<<~JS, element.native)
      window.scrollTo({ top: arguments[0].getBoundingClientRect().top + window.scrollY - 300, behavior: "instant" });
    JS
    evaluate_script("window.scrollY").tap { |y| assert_operator y, :>, 500 }
  end

  test "a filter keeps the scroll position" do
    sign_in @admin
    visit projection_portefeuille_path
    box = find("input[type=checkbox][name='pc_risques[]'][value='Santé']", visible: :all)
    before = scroll_to_and_measure(find("#comptes table"))

    # The box is ticked, then its filter applied with its "Appliquer" button: ticking alone leaves the menu open.
    execute_script("arguments[0].click(); arguments[0].closest('details').querySelector('.checklist-filter-apply').click()", box.native)
    assert_selector "input[type=checkbox][name='pc_risques[]'][value='Santé'][checked]", visible: :all
    assert_in_delta before, evaluate_script("window.scrollY"), 5
  end

  test "a bulk action keeps the scroll position" do
    sign_in @admin
    visit projection_portefeuille_path
    before = within("#comptes") do
      boxes = all("input[type=checkbox][name='keys[]']", minimum: 10)
      y = scroll_to_and_measure(boxes[-3])
      boxes[-3].check
      find("select[name=target]").find("option", text: /\ABob/).select_option
      # Clicked from script: Selenium would otherwise scroll the bulk bar into view first.
      execute_script("window.scrollTo({ top: #{y}, behavior: 'instant' }); arguments[0].click()", find_button("Attribuer").native)
      y
    end
    assert_text "1 compte mis à jour dans la projection."
    # The notice now shown above the page pushes it down a little; without the fix it jumps by hundreds of pixels.
    assert_in_delta before, evaluate_script("window.scrollY"), 60
  end
end
