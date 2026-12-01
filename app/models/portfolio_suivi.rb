# Who follows an account in "Attribution portefeuille" and its projection: its AM ("am") or its CSM ("csm"), each as
# the BO names them (bi_accounts.am_email / csm_email). The two portfolios are counted, capped and projected apart:
# a CSM's accounts never weigh on an AM's ceiling, and the CSM projection has its own departures, recruits, teams
# and moves (the "suivi" column of the projection tables).
class PortfolioSuivi
  KEYS = %w[am csm].freeze

  attr_reader :key

  # The page's ?suivi= param; anything else is the AM portfolio, the page's historical default.
  def self.from_param(value)
    new(KEYS.include?(value.to_s) ? value.to_s : "am")
  end

  def initialize(key)
    raise ArgumentError, "suivi inconnu : #{key.inspect}" unless KEYS.include?(key.to_s)

    @key = key.to_s
  end

  def am?
    key == "am"
  end

  def csm?
    key == "csm"
  end

  # The other side: the CSMs beside the AMs, and the other way round.
  def other
    PortfolioSuivi.new(am? ? "csm" : "am")
  end

  # "AM" / "CSM", as the page words the holder of a portfolio.
  def label
    key.upcase
  end

  def to_s
    key
  end
  alias_method :to_param, :to_s

  def email_of(account)
    account.public_send(:"#{key}_email")
  end

  def name_of(account)
    account.public_send(:"#{key}_name")
  end

  # The app users BO holders are matched to by e-mail. An AM is someone who can own companies (lecteurs excluded);
  # a CSM is a lecteur by rights (User role "CSM"), so every active user counts.
  def users
    csm? ? User.active : User.assignable
  end

  # Roles listed even without any account yet: they are meant to carry such a portfolio.
  def portfolio_roles
    csm? ? User::CSM_PORTFOLIO_ROLES : User::PORTFOLIO_ROLES
  end

  # A person's ceiling of accounts on this side, by role, as set in "Gestion des droits" (AccountLimit).
  def account_limit(role)
    return AccountLimit.default_for(key, nil) if role.nil?
    account_limits.fetch(role)
  end

  # { role => ceiling } on this side, read once per PortfolioSuivi.
  def account_limits
    @account_limits ||= AccountLimit.table(key)
  end

  # A BO holder unknown to the app: on the CSM side, most likely a CSM not created yet.
  def hors_outil_limit
    csm? ? account_limits.fetch(:csm) : AccountLimit.default_for(key, nil)
  end

  def ==(other)
    other.is_a?(PortfolioSuivi) && other.key == key
  end
  alias_method :eql?, :==

  def hash
    key.hash
  end
end
