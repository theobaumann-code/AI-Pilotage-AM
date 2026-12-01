require "digest"

# "Coordination du paramétrage": where the subscription of each onboarding card stands, product by product. The card's
# HubSpot deal leads to its BO user pros (DealBoLinks, or failing that DealBoLinks#read_by_name); their group - the
# other user pros of their company set, and those sharing a contract group - holds the active internal contracts (santé, prévoyance). One product per contract
# offer and collège; its status is the best of its contracts' subscription_status:
#   Signé                      - signed, in analysis by the ops (4) or sent to the insurer (5), on at least one contract;
#   En attente de signature    - waiting for the client's signature (3) on at least one;
#   Souscription non démarrée  - any other status (initiated, incomplete, contract preparation, canceled...).
# Its set-up, from the contracts' operation_status (the Ops status): Non paramétré while every contract is "Contrat à
# revoir" (0, to_be_reviewed), Paramétré once at least one has any other status.
# The codes were matched to the BO's names on s_internal_contract_subscription_status_transitions and
# s_internal_contract_operation_status_transitions (2026-11-26).
class BoSubscriptions
  CACHE_TTL = 15.minutes
  SIGNED = "Signé".freeze
  WAITING = "En attente de signature".freeze
  NOT_STARTED = "Souscription non démarrée".freeze
  # Best first: a product takes the best status among its contracts.
  STATUSES = [ SIGNED, WAITING, NOT_STARTED ].freeze
  SIGNED_CODES = [ 4, 5 ].freeze
  WAITING_CODES = [ 3 ].freeze
  SET_UP = "Paramétré".freeze
  PARTLY_SET_UP = "Partiellement paramétré".freeze
  NOT_SET_UP = "Non paramétré".freeze
  # A product is Paramétré or not; a card can be partly so.
  SETTING_STATUSES = [ SET_UP, PARTLY_SET_UP, NOT_SET_UP ].freeze
  TO_REVIEW_CODE = 0
  RISKS = { "CompanyHealthMutualInternalContract" => "Santé", "CompanyProvidentInsuranceInternalContract" => "Prévoyance" }.freeze

  Product = Struct.new(:risk, :name, :college, :status, :setting, keyword_init: true) do
    def label
      [ risk, name.presence, college.presence ].compact.join(" · ")
    end
  end

  # One card's products, and the statuses it shows. Subscription: Signé once every product is signed, Souscription non
  # démarrée when none has started (or there is no contract at all), En attente de signature in between. Set-up:
  # Paramétré once every product is, Non paramétré when none is (or no contract), Partiellement paramétré in between.
  # by_name: its BO records were found only by the HubSpot company's name (DealBoLinks#read_by_name), to be checked.
  Card = Struct.new(:products, :by_name) do
    def status
      return NOT_STARTED if products.empty? || products.all? { |p| p.status == NOT_STARTED }
      return SIGNED if products.all? { |p| p.status == SIGNED }

      WAITING
    end

    def setting_status
      return NOT_SET_UP if products.empty? || products.all? { |p| p.setting == NOT_SET_UP }
      return SET_UP if products.all? { |p| p.setting == SET_UP }

      PARTLY_SET_UP
    end

    def count(status)
      products.count { |p| p.status == status }
    end

    def setting_count(setting)
      products.count { |p| p.setting == setting }
    end

    # Sorts the cards from the furthest on: their status, then how many products are signed, then waiting, then one
    # with contracts before one with none.
    def rank
      [ STATUSES.index(status), -count(SIGNED), -count(WAITING), -products.size ]
    end

    def setting_rank
      [ SETTING_STATUSES.index(setting_status), -setting_count(SET_UP), -products.size ]
    end
  end

  def self.status_for(code)
    if SIGNED_CODES.include?(code) then SIGNED
    elsif WAITING_CODES.include?(code) then WAITING
    else NOT_STARTED
    end
  end

  def initialize(client: nil, links: nil, dataset: ENV.fetch("BI_BIGQUERY_DATASET", "BI_EU"), cache: Rails.cache)
    @client = client
    @links = links
    @dataset = dataset
    @cache = cache
  end

  # { HubSpot deal id => Card }, for every deal id given (a deal with no BO record or no contract: a Card with no product).
  # Raises BigQueryClient::QueryError when the BI can't be read.
  def read(deal_ids)
    ids = Array(deal_ids).map(&:to_s).grep(/\A\d+\z/).uniq.sort
    return {} if ids.empty?

    user_pros = links.read(ids)
    by_name = links.read_by_name(ids - user_pros.keys)
    user_pros = user_pros.merge(by_name)
    rows = if user_pros.empty?
      []
    else
      key = Digest::SHA256.hexdigest(user_pros.sort.to_json)
      @cache.fetch([ "bo-subscriptions-v2", key ], expires_in: CACHE_TTL) { client.query(sql(user_pros)) }
    end
    by_deal = rows.group_by { |row| row["deal_id"].to_s }
    ids.index_with { |id| Card.new(products(by_deal.fetch(id, [])), by_name.key?(id)) }
  end

  def sql(user_pros)
    dataset = "`#{project_id}.#{@dataset}`"
    pairs = user_pros.flat_map { |deal_id, ups| ups.map { |up| "STRUCT('#{deal_id.to_s.delete("^0-9")}' AS deal_id, #{up.to_i} AS user_pro_id)" } }
    <<~SQL
      WITH links AS (
        SELECT * FROM UNNEST([#{pairs.join(", ")}])
      ),
      members AS (
        SELECT user_pro_id, company_set_id
        FROM #{dataset}.s_company_setings
        QUALIFY ROW_NUMBER() OVER (PARTITION BY user_pro_id ORDER BY created_at DESC, id DESC) = 1
      ),
      deal_user_pros AS (
        SELECT deal_id, user_pro_id FROM links
        UNION DISTINCT
        SELECT l.deal_id, m2.user_pro_id
        FROM links l
        JOIN members m ON m.user_pro_id = l.user_pro_id
        JOIN members m2 ON m2.company_set_id = m.company_set_id
      ),
      contracts AS (
        SELECT id, user_pro_id, group_id, type, TRIM(IFNULL(product_name, '')) AS product_name,
          TRIM(IFNULL(college, '')) AS college, subscription_status, operation_status
        FROM #{dataset}.internal_contracts
        WHERE contract_status = 'Actif' AND type IN UNNEST(#{RISKS.keys.to_json.tr('"', "'")})
        QUALIFY ROW_NUMBER() OVER (PARTITION BY id ORDER BY updated_at DESC) = 1
      ),
      deal_groups AS (
        SELECT DISTINCT d.deal_id, c.group_id
        FROM deal_user_pros d JOIN contracts c USING (user_pro_id)
        WHERE c.group_id IS NOT NULL
      )
      SELECT DISTINCT deal_id, id, type, product_name, college, subscription_status, operation_status FROM (
        SELECT d.deal_id, c.* FROM deal_user_pros d JOIN contracts c USING (user_pro_id)
        UNION ALL
        SELECT g.deal_id, c.* FROM deal_groups g JOIN contracts c USING (group_id)
      )
    SQL
  end

  private

  # The contracts of one deal, one product per risk, offer and collège, sorted by risk then name.
  def products(rows)
    rows.group_by { |r| [ RISKS[r["type"]], r["product_name"].to_s.squish, r["college"].to_s.squish ] }.map do |(risk, name, college), contracts|
      status = contracts.map { |c| self.class.status_for(c["subscription_status"].to_i) }.min_by { |s| STATUSES.index(s) }
      # A contract with no Ops status yet counts as still to review.
      set_up = contracts.any? { |c| !c["operation_status"].nil? && c["operation_status"].to_i != TO_REVIEW_CODE }
      Product.new(risk: risk, name: name, college: college, status: status, setting: set_up ? SET_UP : NOT_SET_UP)
    end.sort_by { |p| [ p.risk.to_s, p.name.downcase, p.college.downcase ] }
  end

  def links
    @links ||= DealBoLinks.new(client: @client)
  end

  def client
    @client ||= BigQueryClient.new(credentials_json: ENV["BI_BIGQUERY_CREDENTIALS_JSON"], project_id: project_id,
      location: ENV.fetch("BI_BIGQUERY_LOCATION", "EU"))
  end

  def project_id
    ENV.fetch("BI_BIGQUERY_PROJECT_ID", "dogwood-method-256009")
  end
end
