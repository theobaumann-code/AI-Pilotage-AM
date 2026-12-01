# One account as the BI sees it, refreshed by BiPortfolioSync: a company set (kind "set"), or a user pro that
# belongs to no set (kind "user_pro"). Its AM is the set's "responsable AM" when there is a set, the user pro's
# own otherwise, and its CSM likewise - read-only here, they change in the BO. Feeds "Attribution portefeuille"
# for the next campaign, on the AM side and on the CSM side (PortfolioSuivi).
class BiAccount < ApplicationRecord
  KINDS = { "set" => "Company set", "user_pro" => "Entreprise" }.freeze

  # "Comptes sans AM" (and "sans CSM", same criteria): unassigned accounts worth giving to someone - over 2 000 € of
  # ARR, and over 5 000 € unless they hold at least one standard health product (any offer but "sur mesure").
  SANS_AM_MIN_ARR = 2_000
  SANS_AM_MIN_ARR_WITHOUT_STANDARD = 5_000

  # A client the AM still has to look after: at least one active health or provident contract, those of a client
  # signed and still onboarding included (onboarding?). Accounts whose contracts are all terminated are left out of the
  # AMs' portfolios altogether.
  scope :active, -> { where("contracts_count > 0") }
  # suivi: "am" or "csm" (or a PortfolioSuivi) - whose portfolio the account is or isn't in. The column comes from
  # this fixed list, never from the suivi's own text.
  HOLDER_EMAIL_COLUMNS = { "am" => :am_email, "csm" => :csm_email }.freeze
  scope :with_holder, ->(suivi) { where.not(HOLDER_EMAIL_COLUMNS.fetch(suivi.to_s) => nil) }
  scope :without_holder, ->(suivi) { where(HOLDER_EMAIL_COLUMNS.fetch(suivi.to_s) => nil) }
  scope :with_am, -> { with_holder("am") }
  scope :without_am, -> { without_holder("am") }

  def self.last_synced_at
    maximum(:synced_at)
  end

  def self.sans_am
    sans_holder("am")
  end

  def self.sans_holder(suivi)
    without_holder(suivi).where("arr > ?", SANS_AM_MIN_ARR)
      .where("arr >= ? OR has_standard_sante", SANS_AM_MIN_ARR_WITHOUT_STANDARD)
  end

  # The ARR columns, as BiPortfolioSync stores them for each reading of an account's ARR (arr_variants): "engine",
  # the Analytics choice contract by contract, and "invoice", the real invoicing wherever a contract has one.
  ARR_COLUMNS = %w[arr arr_sante arr_prevoyance arr_billed arr_estimated contracts_estimated arr_source arr_calculation].freeze

  # How the ARR was obtained, as Analytics words it, except for the contracts valued at the reference quarter's invoicing.
  def arr_source_label
    return if arr_calculation.blank?

    source = AnalyticsArr.source_label(arr_calculation)
    return source unless arr_calculation["reference_contracts"].to_i.positive?

    quarter = arr_calculation["reference_quarter"]
    covered = arr_calculation["covered_contracts"].to_i
    source.merge(detail: [ "#{quarter} annualisé", *(source[:detail] unless arr_source == "invoice") ].join(" + "),
                 title: [ "Facturation du #{quarter} annualisée pour les contrats signés avant le 1er juin #{quarter.last(4)}.",
                          ("#{covered} contrat(s) sans salarié visible non valorisé(s) : leurs salariés sont facturés sur un " \
                           "contrat du même risque." if covered.positive?),
                          source[:title][/Partie estimée.*/m] ].compact.join(" "))
  end

  # Forcing the real invoicing changes something only when an estimated contract has an invoice to fall back on.
  def arr_forcable?
    arr_variants.present?
  end

  def invoice_arr
    arr_variants&.dig("invoice", "arr")
  end

  # Switches the stored ARR to the other reading - BiArrOverride keeps the choice for the next syncs.
  def apply_arr_variant!(forced)
    return unless arr_forcable?

    update!(arr_variants.fetch(forced ? "invoice" : "engine").slice(*ARR_COLUMNS).merge(arr_forced: forced))
  end

  def kind_label
    KINDS.fetch(kind, kind)
  end

  BO_BASE = "https://www.sidecare.com/administration".freeze

  # The account's page in the BO: bi_id is the company set's id, or the user pro's.
  def bo_url
    "#{BO_BASE}/#{set? ? 'company_sets' : 'user_pros'}/#{bi_id}"
  end

  def set?
    kind == "set"
  end

  # A new client: signed, but none of its contracts taken up by the ops yet (BiPortfolioSync) - an onboarding in progress.
  def onboarding?
    contracts_count.positive? && onboarding_contracts_count == contracts_count
  end

  def risque
    if has_sante && has_prevoyance then "Double risque"
    elsif has_sante then "Santé"
    elsif has_prevoyance then "Prévoyance"
    end
  end

  # The risk the account doesn't hold yet - what an AM can sell it on top.
  def upsell_produit
    if has_sante && !has_prevoyance then "Prévoyance"
    elsif has_prevoyance && !has_sante then "Mutuelle"
    end
  end

  def upsell?
    upsell_produit.present?
  end

  # Same per-employee formula as the upsells entered by hand (UpsellDeal), on the account's BO headcount.
  def upsell_amount
    return 0.0 unless upsell?

    (UpsellDeal.rate_per_employee_for(upsell_produit) * employees_count.to_i).round(2)
  end
end
