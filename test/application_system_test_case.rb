require "test_helper"
require "capybara/selenium/driver"

# Capybara 3.40 resets Chrome between tests by clearing the storage of every origin at once (origin "*"), which Chrome
# 158+ rejects ("* is not a valid URL"), failing every system test in teardown. Fall back to clearing the cookies and
# the storage of the app's own origin - the only one the tests visit.
module ChromeStorageClearForAnyOrigin
  private

  def execute_cdp(cmd, params = {})
    super
  rescue Selenium::WebDriver::Error::InvalidArgumentError
    raise unless cmd == "Storage.clearDataForOrigin" && params[:origin] == "*"

    super("Network.clearBrowserCookies")
    origin = Capybara.current_session.server&.base_url
    super(cmd, params.merge(origin: origin)) if origin
  end
end
Capybara::Selenium::Driver::ChromeDriver.prepend(ChromeStorageClearForAnyOrigin)

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  include Devise::Test::IntegrationHelpers
  driven_by :selenium, using: :headless_chrome, screen_size: [ 1400, 900 ]
end
