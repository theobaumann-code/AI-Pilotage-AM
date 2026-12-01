# Temporary "Suivi des résiliations" rubric (see ResiliationsEnAttenteController): a BO contract termination created
# in 2026, whatever its status, synced by BiPendingTerminationSync and overlaid live by PendingTerminationsLive. Its
# account is the one "Attribution portefeuille" has (bi_accounts).
class BiPendingTermination < ApplicationRecord
  TYPES = { "InternalContract" => "Contrat SideCare", "ExternalContract" => "Contrat externe" }.freeze
  NO_TYPE = "Non renseigné".freeze
  PRODUCTS = { 1 => "Santé", 2 => "Prévoyance", 3 => "Santé et prévoyance", 4 => "Santé TNS", 5 => "Prévoyance TNS",
               6 => "RC" }.freeze
  OTHER_PRODUCT = "Autre".freeze
  # The BO's operation_status: an integer in the BI, its name over MCP (SidecareMcpClient::STATUSES). Only 1 is
  # confirmed; the other codes follow the BO's declaration order, the 9 codes the BI holds matching its 9 names.
  STATUS_CODES = { 0 => "termination_initiated", 1 => "termination_waiting_for_signature",
                   2 => "termination_signed_in_analysis", 3 => "termination_signed_incomplete",
                   5 => "termination_signed_sent_to_insurer", 7 => "termination_canceled",
                   8 => "termination_sent_by_insuree", 9 => "terminated_by_insurer",
                   10 => "termination_in_preparation" }.freeze
  STATUS_LABELS = { "termination_initiated" => "Initiée", "termination_in_preparation" => "En préparation",
                    "termination_waiting_for_signature" => "En attente de signature",
                    "termination_signed_in_analysis" => "Signée - en analyse",
                    "termination_signed_incomplete" => "Signée - incomplète",
                    "termination_signed_sent_to_insurer" => "Signée - envoyée à l'assureur",
                    "termination_sent_by_insuree" => "Envoyée par l'assuré",
                    "terminated_by_insurer" => "Résiliée par l'assureur",
                    "termination_canceled" => "Annulée" }.freeze
  SIGNED_STATUSES = %w[termination_signed_in_analysis termination_signed_incomplete termination_signed_sent_to_insurer
                       termination_sent_by_insuree terminated_by_insurer].freeze

  # A produit's risk and collège as the BO codes them (product_type, college_type). A "santé et prévoyance"
  # termination covers both risks; a "Mutuelle/Prévoyance" upsell, any letter of either.
  PRODUIT_TYPES = { "Mutuelle" => [ 1, 3, 4 ], "Prévoyance" => [ 2, 3, 5 ], "Mutuelle/Prévoyance" => [ 1, 2, 3, 4, 5 ] }.freeze
  COLLEGE_TYPES = { "Cadre" => 1, "Non cadre" => 2, "Ensemble du personnel" => 3 }.freeze
  LEGAL_FORMS = /\b(sas|sasu|sarl|eurl|sa|sci|snc|selarl|scop)\b/
  BO_URL = "https://www.sidecare.com/administration".freeze

  def self.last_synced_at
    maximum(:synced_at)
  end

  # Each termination with its account (BiAccount, or nil when the BI has none for it).
  def self.with_accounts(terminations = all.to_a)
    accounts = BiAccount.where(bi_id: terminations.map(&:account_bi_id).uniq).index_by { |a| [ a.kind, a.bi_id ] }
    terminations.map { |t| [ t, accounts[[ t.account_kind, t.account_bi_id ]] ] }
  end

  # The produits carry no BO reference: a company is found by name, against a BO user pro's social name or its
  # account's (company set) name, accents, punctuation and legal form left aside.
  def self.name_key(name)
    I18n.transliterate(name.to_s).downcase.gsub(LEGAL_FORMS, "").gsub(/[^a-z0-9]/, "")
  end

  # { deal id => its 2026 terminations on the same company, risk and collège (see covers?), the one that counts first }, among
  # `terminations` ([termination, account] pairs). A name that matches one user pro of a group stands for the whole
  # group: the terminations are looked for on every user pro of the company set. The BO often keeps an abandoned
  # letter next to the one that went through, so a signed termination wins over one still in progress, which wins
  # over a canceled one; the latest first within each.
  def self.matches_for(deals, terminations = with_accounts)
    accounts_by_name = Hash.new { |h, k| h[k] = Set.new }
    by_account = Hash.new { |h, k| h[k] = [] }
    terminations.each do |t, account|
      key = [ t.account_kind, t.account_bi_id ]
      by_account[key] << t
      [ t.social_name, account&.name ].map { |n| name_key(n) }.reject(&:blank?).each { |n| accounts_by_name[n] << key }
    end
    deals.to_h do |deal|
      accounts = accounts_by_name.fetch(name_key(deal.company.name), [])
      matches = accounts.flat_map { |key| by_account[key] }.select { |t| t.covers?(deal) }
      [ deal.id, matches.sort_by { |t| [ t.rank, t.created_on || Date.new(0), t.bi_id ] }.reverse ]
    end
  end

  # { deal id => the termination that counts for it (nil when there is none) } - see matches_for.
  def self.latest_for(deals, terminations = with_accounts)
    matches_for(deals, terminations).transform_values(&:first)
  end

  # { deal id => [kind, BO id] } of the BO company a produit belongs to, for a produit with no termination to link
  # to: a user pro whose social name matches the company's, otherwise a company set ("set") of that name, otherwise
  # none. Names come from the terminations and from bi_accounts (user pros outside any set, and sets).
  def self.bo_companies_for(deals, terminations = with_accounts)
    user_pros = Hash.new { |h, k| h[k] = [] }
    sets = Hash.new { |h, k| h[k] = [] }
    terminations.each do |t, account|
      user_pros[name_key(t.social_name)] << t.user_pro_id if t.user_pro_id
      sets[name_key(account.name)] << account.bi_id if account&.set?
    end
    BiAccount.pluck(:kind, :bi_id, :name).each do |kind, bi_id, name|
      (kind == "set" ? sets : user_pros)[name_key(name)] << bi_id
    end
    deals.to_h do |deal|
      key = name_key(deal.company.name)
      found = if key.blank? then nil
      elsif user_pros.key?(key) then [ "user_pro", user_pros[key].min ]
      elsif sets.key?(key) then [ "set", sets[key].min ]
      end
      [ deal.id, found ]
    end
  end

  def self.bo_company_url(kind, id)
    "#{BO_URL}/#{kind == 'set' ? 'company_sets' : 'user_pros'}/#{id}"
  end

  def bo_url
    "#{BO_URL}/contract_terminations/#{bi_id}"
  end

  # An upsell's collège is only a default (UpsellDeal), so its letters are matched on the risk alone.
  def covers?(deal)
    PRODUIT_TYPES.fetch(deal.produit, []).include?(product_type) &&
      (deal.is_a?(UpsellDeal) || COLLEGE_TYPES[deal.college] == college_type)
  end

  # A canceled termination leaves its produit without a letter.
  def canceled?
    STATUS_CODES[operation_status] == "termination_canceled"
  end

  # Signed by the client (whatever came after): the termination went through for the year.
  def signed?
    SIGNED_STATUSES.include?(STATUS_CODES[operation_status])
  end

  # Which of a produit's terminations counts: signed (2), still in progress (1), canceled (0).
  def rank
    if signed? then 2
    elsif canceled? then 0
    else 1
    end
  end

  def type_label
    TYPES.fetch(terminable_type, NO_TYPE)
  end

  def product_label
    PRODUCTS.fetch(product_type, OTHER_PRODUCT)
  end

  def status_label
    STATUS_LABELS.fetch(STATUS_CODES[operation_status]) { "Statut BO #{operation_status.nil? ? '?' : operation_status}" }
  end
end
