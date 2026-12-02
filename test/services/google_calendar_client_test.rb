require "test_helper"

class GoogleCalendarClientTest < ActiveSupport::TestCase
  def client(pages, requests: [])
    transport = lambda do |request|
      requests << request
      JSON.generate(pages.shift)
    end
    GoogleCalendarClient.new(credentials_json: "{}", transport: transport, token_provider: ->(email) { "token-#{email}" })
  end

  test "reads the sales' agenda as them, page after page, each event on its Paris day" do
    requests = []
    pages = [
      { "items" => [ { "summary" => "Onboarding Acme", "start" => { "dateTime" => "2026-12-09T23:30:00Z" } },
                     { "summary" => "Onboarding Annulé", "status" => "cancelled", "start" => { "date" => "2026-12-10" } } ],
        "nextPageToken" => "p2" },
      { "items" => [ { "summary" => "Onboarding Beta", "start" => { "date" => "2026-12-11" } } ] }
    ]
    events = client(pages, requests: requests).events("marc@sidecare.com", from: Time.utc(2026, 12, 1), to: Time.utc(2027, 1, 1), query: "Onboarding")
    assert_equal [ [ "Onboarding Acme", Date.new(2026, 12, 10) ], [ "Onboarding Beta", Date.new(2026, 12, 11) ] ],
                 events.map { |e| [ e.title, e.date ] }
    assert_equal "/calendar/v3/calendars/marc%40sidecare.com/events", requests.first.uri.path
    assert_equal "Bearer token-marc@sidecare.com", requests.first["Authorization"]
    assert_includes requests.first.uri.query, "singleEvents=true"
    assert_includes requests.last.uri.query, "pageToken=p2"
  end

  test "refuses to call Google unconfigured" do
    assert_raises(GoogleCalendarClient::Error) do
      GoogleCalendarClient.new(credentials_json: nil).events("a@sidecare.com", from: Time.current, to: Time.current, query: "x")
    end
  end
end
