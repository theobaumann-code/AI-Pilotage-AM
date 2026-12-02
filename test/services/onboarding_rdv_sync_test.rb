require "test_helper"

# Dates the onboarding cards from their sales' Google Agenda, only when the meeting leaves no doubt.
class OnboardingRdvSyncTest < ActiveSupport::TestCase
  Event = GoogleCalendarClient::Event

  # A calendar answering { email => events }, and failing for an agenda it doesn't know.
  class FakeCalendar
    attr_reader :asked

    def initialize(agendas)
      @agendas = agendas
      @asked = []
    end

    def events(email, from:, to:, query:)
      @asked << [ email, query ]
      @agendas.fetch(email) { raise GoogleCalendarClient::Error, "HTTP 403" }
    end
  end

  setup do
    @am = User.create!(email: "am-rdv@sidecare.com", name: "Claire AM", active: true, poste: User::POSTE_AM)
    @emails = { "Marc Sales" => "marc@sidecare.com", "Léa Vente" => "lea@sidecare.com" }
  end

  def card(id, name, sales: "Marc Sales", **attrs)
    HubspotDealAssignment.create!(hubspot_deal_id: id, deal_name: name, sales_name: sales, user: @am, **attrs)
  end

  def sync(agendas)
    OnboardingRdvSync.sync!(calendar: FakeCalendar.new(agendas), sales_emails: @emails)
  end

  test "reads the client of an onboarding meeting's title" do
    assert_equal %w[acme], OnboardingRdvSync.client_words("Onboarding - Acme SAS")
    assert_equal %w[garage beta], OnboardingRdvSync.client_words("onboarding : Garage Bêta")
    assert_equal %w[acme], OnboardingRdvSync.client_words("Onboarding SideCare x Acme")
    assert_nil OnboardingRdvSync.client_words("Point Acme onboarding")
    assert OnboardingRdvSync.same_client?(%w[acme], "ACME Santé 2026")
    assert OnboardingRdvSync.same_client?(%w[acme industries], "Acme")
    assert_not OnboardingRdvSync.same_client?(%w[acme], "Acmeco")
    assert_not OnboardingRdvSync.same_client?(%w[ab], "AB")
    assert_not OnboardingRdvSync.same_client?([], "Acme")
  end

  test "dates the card from its sales' meeting, and says it comes from the agenda" do
    acme = card("1", "Acme Santé")
    result = sync("marc@sidecare.com" => [ Event.new(title: "Onboarding Acme", date: Date.current + 5),
                                           Event.new(title: "Démo Acme", date: Date.current + 2) ])
    assert_equal 1, result.filled
    assert_equal Date.current + 5, acme.reload.date_rdv
    assert acme.date_rdv_from_calendar
  end

  test "leaves the date to fill by hand when in doubt" do
    two_days = card("1", "Acme")
    shared = card("2", "Garage Beta")
    card("3", "Garage Beta Nord")
    nothing = card("4", "Pharmacie Gamma")
    sync("marc@sidecare.com" => [
      Event.new(title: "Onboarding Acme", date: Date.current + 3), Event.new(title: "Onboarding Acme", date: Date.current + 9),
      Event.new(title: "Onboarding Garage Beta", date: Date.current + 4)
    ])
    assert_nil two_days.reload.date_rdv, "two days for one card"
    assert_nil shared.reload.date_rdv, "a meeting that may be another card's"
    assert_nil nothing.reload.date_rdv, "no meeting"
  end

  test "never overwrites a date set by hand, follows a moved meeting, skips done cards" do
    manual = card("1", "Acme", date_rdv: Date.current + 1)
    synced = card("2", "Delta", date_rdv: Date.current + 1, date_rdv_from_calendar: true)
    done = card("3", "Omega", onboarding_step: "Onboarding fait", date_rdv: Date.current - 1,
                **HubspotDealAssignment::CHECKS.keys.index_with(true))
    sync("marc@sidecare.com" => [ Event.new(title: "Onboarding Acme", date: Date.current + 6),
                                  Event.new(title: "Onboarding Delta", date: Date.current + 8),
                                  Event.new(title: "Onboarding Omega", date: Date.current + 8) ])
    assert_equal Date.current + 1, manual.reload.date_rdv
    assert_equal Date.current + 8, synced.reload.date_rdv
    assert_equal Date.current - 1, done.reload.date_rdv
  end

  test "goes on without a sales whose agenda can't be read or whose email is unknown" do
    card("1", "Acme", sales: "Léa Vente")
    card("2", "Delta", sales: "Inconnu Sales")
    beta = card("3", "Beta")
    result = sync("marc@sidecare.com" => [ Event.new(title: "Onboarding Beta", date: Date.current + 2) ])
    assert_equal [ "Léa Vente", "Inconnu Sales" ].sort, result.skipped_sales.sort
    assert_equal Date.current + 2, beta.reload.date_rdv
  end

  test "finds the sales whatever the accents and case of the name on the card" do
    acme = card("1", "Acme", sales: "lea  vente")
    sync("lea@sidecare.com" => [ Event.new(title: "Onboarding Acme", date: Date.current + 2) ])
    assert_equal Date.current + 2, acme.reload.date_rdv
  end
end
