# Fills in the "Date rdv" of the "Onboarding en cours" cards from the Google Agenda of each card's sales: a meeting
# titled "Onboarding <client>" ("Onboarding Acme", "Onboarding - Acme SAS"...) dates the card of that client. Only
# when there is no doubt: one card for the meeting, one day for the card. Otherwise the date stays to be filled by
# hand. A date typed by hand is never overwritten; a date read from the agenda follows the meeting if it moves.
class OnboardingRdvSync
  QUERY = "Onboarding".freeze
  # Legal forms and filler words left out when comparing a meeting's client with a card's deal name.
  NOISE = %w[sas sasu sarl sa eurl sci snc scop selarl sidecare x].freeze
  # The meetings considered: a little before the card was created (the rdv may be set while the deal is signed), up
  # to a year ahead.
  LOOKBACK = 30.days
  LOOKAHEAD = 1.year

  Result = Struct.new(:filled, :skipped_sales, keyword_init: true)

  def self.sync!(calendar: GoogleCalendarClient.new, sales_emails: nil)
    new(calendar: calendar, sales_emails: sales_emails).sync!
  end

  # "Onboarding - Acme SAS" => ["acme"]; nil when the title is not an onboarding meeting.
  def self.client_words(title)
    first, *rest = words(title)
    rest - NOISE if first == "onboarding"
  end

  def self.words(text)
    I18n.transliterate(text.to_s).downcase.split(/[^a-z0-9]+/).compact_blank
  end

  # Whether the client named by a meeting is the card's: the one's words found in a row in the other's
  # ("Acme" for the deal "Acme Santé 2026", or "Acme Industries" for the deal "Acme").
  def self.same_client?(client, deal_name)
    deal = words(deal_name) - NOISE
    return false if client.blank? || deal.blank? || client.join.length < 3

    contains?(deal, client) || contains?(client, deal)
  end

  def self.contains?(haystack, needle)
    haystack.each_cons(needle.size).include?(needle)
  end

  def initialize(calendar:, sales_emails: nil)
    @calendar = calendar
    @sales_emails = sales_emails
  end

  def sync!
    filled = 0
    skipped = []
    # The cards of the agenda to read: every card of a sales counts to tell whose meeting it is, even one already
    # dated by hand; only an undone card without a date of its own gets one.
    cards = HubspotDealAssignment.where.not(sales_name: [ nil, "" ]).to_a.group_by(&:sales_name)
    cards.each do |sales_name, sales_cards|
      targets = sales_cards.select { |c| !c.done? && (c.date_rdv.nil? || c.date_rdv_from_calendar) }
      next if targets.empty?

      email = email_of(sales_name)
      next skipped << sales_name if email.nil?

      events = begin
        from = targets.map(&:created_at).min - LOOKBACK
        @calendar.events(email, from: from, to: Time.current + LOOKAHEAD, query: QUERY)
      rescue GoogleCalendarClient::Error => error
        Rails.logger.warn("[OnboardingRdvSync] #{sales_name} : #{error.message}")
        next skipped << sales_name
      end

      filled += targets.count { |card| fill(card, events, sales_cards) }
    end
    Result.new(filled: filled, skipped_sales: skipped)
  end

  private

  # The day of the card's meeting, when its meetings fall on a single day and each is no other card's.
  def fill(card, events, sales_cards)
    days = events.filter_map do |event|
      client = self.class.client_words(event.title)
      next unless self.class.same_client?(client, card.deal_name)
      next unless sales_cards.one? { |c| self.class.same_client?(client, c.deal_name) }

      event.date if event.date >= (card.created_at - LOOKBACK).to_date
    end.uniq
    return false unless days.one? && card.date_rdv != days.first

    card.update(date_rdv: days.first, date_rdv_from_calendar: true).tap do |saved|
      Rails.logger.warn("[OnboardingRdvSync] #{card.deal_name} : #{card.errors.full_messages.to_sentence}") unless saved
    end
  end

  def email_of(sales_name)
    key = self.class.words(sales_name)
    sales_emails.find { |name, _| self.class.words(name) == key }&.last
  end

  # The sales by name: HubSpot's owners, then the app's own accounts.
  def sales_emails
    @sales_emails ||= begin
      hubspot = HubspotClient.configured? ? HubspotClient.new.owner_emails : {}
      User.active.pluck(:name, :email).to_h.merge(hubspot)
    end
  end
end
