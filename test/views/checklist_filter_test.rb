require "test_helper"

class ChecklistFilterTest < ActionDispatch::IntegrationTest
  setup do
    @admin = User.create!(email: "admin-checklist@example.com", name: "Admin Checklist", admin: true, active: true)
    sign_in @admin
  end

  test "checklist filters are initially closed" do
    get pilotage_path
    assert_response :success
    assert_select "details.checklist-filter"
    assert_select "details.checklist-filter[open]", count: 0
  end

  test "active selections stay checked without opening the filter, including on legacy URLs" do
    get pilotage_path, params: { summary_roles: [ "Non accompagné" ], summary_roles_open: "1" }
    assert_response :success
    assert_select "details.checklist-filter[open]", count: 0
    assert_select "details.checklist-filter summary.active", text: /Équipe \(1\)/
    assert_select "details.checklist-filter input[name='summary_roles[]'][value='Non accompagné'][checked]"
  end

  test "ticking a box leaves the menu open: the filter applies on close or with its Appliquer button" do
    get pilotage_path
    assert_response :success
    assert_select "details.checklist-filter:not([data-deferred-submit])", count: 0
    assert_select "details.checklist-filter input[type=checkbox][onchange]", count: 0
    assert_select "details.checklist-filter button[type=submit].checklist-filter-apply", text: "Appliquer"
  end
end
