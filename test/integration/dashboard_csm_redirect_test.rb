require "test_helper"

# "Dashboard CSM" now lives in the CSM section of the KAM toolbox: its old URLs redirect there.
class DashboardCsmRedirectTest < ActionDispatch::IntegrationTest
  NEW_URL = "https://ai-prezantichurn.osc-fr1.scalingo.io/dashboard-csm".freeze

  test "the old pages redirect to the KAM toolbox" do
    get "/dashboard-csm"
    assert_redirected_to NEW_URL
    assert_response :moved_permanently

    { "pilotage" => "pilotage", "experience-client" => "experience", "recap-client" => "clients" }.each do |old_path, new_path|
      get "/dashboard-csm/#{old_path}"
      assert_redirected_to "#{NEW_URL}/#{new_path}"
    end
  end
end
