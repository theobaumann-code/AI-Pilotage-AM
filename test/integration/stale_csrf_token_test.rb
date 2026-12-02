require "test_helper"

# A page left open while the user signs in again in another tab (Devise renews the CSRF token on sign-in): its saves
# came back as a bare 422 "Unprocessable Content" - naming a card's CSM on "Onboarding en cours" right after another.
class StaleCsrfTokenTest < ActionDispatch::IntegrationTest
  # Forgery protection is off in tests, and switching ActionController::Base's flag would reach the tests running in
  # other threads: it is turned on for this thread's requests only (integration requests run in the test's thread).
  module ForgeryProtectionInThisThread
    def protect_against_forgery?
      Thread.current[:stale_csrf_token_test] ? true : super
    end
  end
  ApplicationController.prepend(ForgeryProtectionInThisThread)

  setup do
    Thread.current[:stale_csrf_token_test] = true
    @admin = User.create!(email: "admin-csrf@sidecare.com", name: "Admin Csrf", admin: true, active: true)
    am = User.create!(email: "am-csrf@sidecare.com", name: "Claire AM", active: true, poste: User::POSTE_AM)
    @csm = User.create!(email: "csm-csrf@sidecare.com", name: "Chloé CSM", active: true, poste: User::POSTE_CSM, reader: true)
    @card = HubspotDealAssignment.create!(hubspot_deal_id: "77", deal_name: "Garage Gamma", user: am, assigned_by: @admin)
  end

  teardown do
    Thread.current[:stale_csrf_token_test] = nil
  end

  test "a JSON save from a page opened before a new sign-in says why, and goes through with a fresh token" do
    sign_in @admin
    get onboarding_en_cours_path
    stale = page_token
    post csm_onboarding_en_cours_path, params: { assignment_id: @card.id, csm_id: "" }, headers: json(stale)
    assert_response :no_content, "the page's token is valid until the session is renewed"

    sign_in_again_elsewhere(stale)

    post csm_onboarding_en_cours_path, params: { assignment_id: @card.id, csm_id: @csm.id }, headers: json(stale)
    assert_response :unprocessable_entity
    assert_equal "1", response.headers["X-CSRF-Expired"]
    assert_match(/rechargez-la/, response.parsed_body["error"])
    assert_nil @card.reload.csm

    # What lib/csrf_fetch.js does on X-CSRF-Expired: a fresh token, and the same save again.
    get csrf_token_path, headers: { "Accept" => "application/json" }
    assert_response :success
    assert_equal "no-store", response.headers["Cache-Control"]
    post csm_onboarding_en_cours_path, params: { assignment_id: @card.id, csm_id: @csm.id }, headers: json(response.parsed_body["token"])
    assert_response :no_content
    assert_equal @csm, @card.reload.csm
  end

  test "a form from a stale page goes back to its page, reloaded with a valid token, instead of the 422 page" do
    sign_in @admin
    get onboarding_en_cours_path
    stale = page_token
    sign_in_again_elsewhere(stale)

    post csm_onboarding_en_cours_path, params: { assignment_id: @card.id, csm_id: @csm.id, authenticity_token: stale },
                                       headers: { "Referer" => onboarding_en_cours_url }
    assert_response :see_other
    assert_redirected_to onboarding_en_cours_url
    assert_match(/rechargez-la/, flash[:alert])
    assert_nil @card.reload.csm
  end

  test "without a session any more, no fresh token is handed out" do
    get csrf_token_path, headers: { "Accept" => "application/json" }
    assert_response :unauthorized
  end

  private

  # In another tab, the session is renewed - signed out (Devise resets it), then in again - and with it the CSRF token.
  # A Google sign-in renews it the same way (Devise's clean_up_csrf_token_on_authentication), but its OmniAuth mock is
  # process-wide, and the test helper's sign_in alone keeps the token.
  def sign_in_again_elsewhere(token)
    delete destroy_user_session_path, headers: { "X-CSRF-Token" => token }
    sign_in @admin
    get root_path
    assert_not_equal token, page_token
  end

  def page_token
    css_select("meta[name='csrf-token']").first&.[]("content").tap { |token| assert token.present?, "the page carries its CSRF token" }
  end

  def json(token)
    { "Accept" => "application/json", "X-CSRF-Token" => token }
  end
end
