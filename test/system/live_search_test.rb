require "application_system_test_case"

# Typing in a table's search box re-renders the table or the whole page after each pause: the page must stay where
# it was and the next letters must land in the box. Real keystrokes, so that a lost focus shows up.
class LiveSearchTest < ApplicationSystemTestCase
  setup do
    @admin = User.create!(email: "search-admin@example.com", name: "Search Admin", admin: true, active: true)
    User.create!(email: "alice-search@sidecare.com", name: "Alice", active: true)
    60.times do |i|
      BiAccount.create!(kind: "set", bi_id: i + 1, name: "Compte #{format('%02d', i)}", contracts_count: 1, synced_at: Time.current,
        am_email: "alice-search@sidecare.com", arr: 3000 + i, has_sante: true, has_standard_sante: true)
      BiAccount.create!(kind: "set", bi_id: i + 1001, name: "Libre #{format('%02d', i)}", contracts_count: 1, synced_at: Time.current,
        arr: 9000 + i, has_sante: true, has_standard_sante: true)
    end
  end

  def press(keys)
    page.driver.browser.action.send_keys(keys).perform
  end

  { "pc_q" => [ :projection_portefeuille_path, "Compte" ], "ps_q" => [ :projection_portefeuille_path, "Libre" ],
    "ent_q" => [ :attribution_portefeuille_path, "Compte" ], "sam_q" => [ :attribution_portefeuille_path, "Libre" ] }.each do |field, (path, name)|
    test "typing in #{field} keeps the scroll position and the focus" do
      sign_in @admin
      visit send(path)
      input = find("input[name=#{field}]")
      execute_script(<<~JS, input.native)
        window.scrollTo({ top: arguments[0].getBoundingClientRect().top + window.scrollY - 200, behavior: "instant" });
        arguments[0].focus({ preventScroll: true });
      JS
      before = evaluate_script("window.scrollY")
      assert_operator before, :>, 500

      press(name)
      assert_selector "input[name=#{field}][value='#{name}']", visible: :all
      sleep 0.5 # The results of the first search are in: the box has been replaced.
      press(" 0")
      assert_selector "input[name=#{field}][value='#{name} 0']", visible: :all
      assert_no_text "#{name} 59"

      assert_in_delta before, evaluate_script("window.scrollY"), 5
      assert_equal field, evaluate_script("document.activeElement.name")
    end
  end
end
