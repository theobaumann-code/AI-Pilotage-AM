require "test_helper"

class BiPortfolioSyncTest < ActiveSupport::TestCase
  FakeClient = Struct.new(:rows) do
    attr_reader :sql

    def query(sql)
      @sql = sql
      rows
    end
  end

  def bi_row(id, contract_id = nil, **attrs)
    { "kind" => "set", "account_id" => id, "name" => "Set #{id}", "siren" => nil, "user_pros_count" => 3,
      "am_email" => " AM@SideCare.com ", "am_name" => "Am Bi", "employees_count" => 12,
      "account_contract_id" => contract_id, "risque" => "sante", "standard" => true }
      .merge(contract_id ? engine_row(contract_id) : {}).merge(attrs)
  end

  # A health contract the engine values at its tariff: 100 visibles × 80/98,85 % × 50 € × 12 × 10 %.
  def engine_row(contract_id)
    { "contract_id" => contract_id, "contract_type" => "CompanyHealthMutualInternalContract", "start_date" => "2025-01-01",
      "visible_employees" => 100, "effective_salaries" => 100, "group_risk_visibles" => 100, "group_risk_signed" => 100,
      "total_commission_rate" => 0.1, "source_detail" => "fee", "calculation_confidence" => "medium",
      "pricing_reference" => "Tarif simple du contrat", "monthly_premium_per_employee" => 50.0, "months_invoiced" => 0,
      "has_readiness" => false, "observed_on" => "2026-10-28" }
  end

  test "replaces every account with what the BI returns, its ARR added up contract by contract" do
    BiAccount.create!(kind: "set", bi_id: 999, name: "Ancien", synced_at: 1.day.ago)
    provident = engine_row(11).merge("contract_type" => "CompanyProvidentInsuranceInternalContract", "risque" => "prevoyance",
                                     "source_detail" => "dsn_recent", "monthly_premium_per_employee" => 20.0)
    client = FakeClient.new([ bi_row(1, 10, "standard" => false), bi_row(1, 11).merge(provident),
                              bi_row(2, nil, "kind" => "user_pro", "am_email" => nil, "am_name" => nil) ])

    assert_equal 2, BiPortfolioSync.new(client: client).sync!
    assert_equal [ 1, 2 ], BiAccount.order(:bi_id).pluck(:bi_id), "the stale account is gone"
    first = BiAccount.find_by!(bi_id: 1)
    sante = (100 * 0.80 / 0.9885 * 600 * 0.1 / 1.1532).round(2)
    prevoyance = (100 * 0.95 / 0.973 * 240 * 0.1).round(2)
    assert_equal [ "am@sidecare.com", sante, prevoyance ], [ first.am_email, first.arr_sante.to_f, first.arr_prevoyance.to_f ]
    assert_equal [ 2, 2, "estimation" ], [ first.contracts_count, first.contracts_estimated, first.arr_source ]
    assert_equal %w[fee dsn_recent], first.arr_calculation["source_details"]
    assert first.has_sur_mesure_sante
    assert_not first.has_standard_sante

    second = BiAccount.find_by!(bi_id: 2)
    assert_nil second.am_email
    assert_equal [ 0, nil ], [ second.contracts_count, second.arr_calculation ]
    assert_match "`dogwood-method-256009.BI_EU`.s_company_sets", client.sql
  end

  test "keeps each account's CSM beside its AM, e-mail normalised like the AM's" do
    client = FakeClient.new([ bi_row(1, nil, "csm_email" => " CSM@SideCare.com ", "csm_name" => " Csm Bi "),
                              bi_row(2, nil, "csm_email" => nil, "csm_name" => nil) ])
    BiPortfolioSync.new(client: client).sync!
    assert_equal [ "csm@sidecare.com", "Csm Bi" ], BiAccount.find_by!(bi_id: 1).slice(:csm_email, :csm_name).values
    assert_equal [ nil, nil ], BiAccount.find_by!(bi_id: 2).slice(:csm_email, :csm_name).values
    assert_match "csm_administrator_id AS csm_id", client.sql
  end

  test "an empty answer raises and keeps the accounts already there" do
    BiAccount.create!(kind: "set", bi_id: 1, name: "Garde", synced_at: 1.day.ago)
    assert_raises(BigQueryClient::QueryError) { BiPortfolioSync.new(client: FakeClient.new([])).sync! }
    assert_equal 1, BiAccount.count
  end

  test "repeated BI rows do not inflate a contract's ARR or the account's contract count" do
    health = bi_row(1, 10)
    provident = bi_row(1, 11, "contract_type" => "CompanyProvidentInsuranceInternalContract", "risque" => "prevoyance",
                               "source_detail" => "dsn_recent", "monthly_premium_per_employee" => 20.0)
    client = FakeClient.new([ health, health.deep_dup, provident ])

    assert_equal 1, BiPortfolioSync.new(client: client).sync!
    account = BiAccount.find_by!(bi_id: 1)
    expected_health = 100 * 0.80 / 0.9885 * 600 * 0.1 / 1.1532
    expected_provident = 100 * 0.95 / 0.973 * 240 * 0.1
    assert_equal (expected_health + expected_provident).round(2), account.arr.to_f
    assert_equal expected_health.round(2), account.arr_sante.to_f
    assert_equal expected_provident.round(2), account.arr_prevoyance.to_f
    assert_equal [ 2, 2 ], [ account.contracts_count, account.contracts_estimated ]
    assert_equal 4, account.arr_calculation["population_projections"].size
  end

  # Estimated although invoiced: the invoice isn't representative yet (readiness not met).
  def invoiced_estimate_row(id, contract_id)
    bi_row(id, contract_id, "has_readiness" => true, "readiness_eligible" => false, "readiness_reason" => "population incomplète",
                            "months_invoiced" => 2, "factured_primes_annualisees" => 60_000.0, "factured_arr" => 6_000.0)
  end

  test "an estimated account with invoices keeps both readings, and a forced one takes the invoiced ARR" do
    BiArrOverride.create!(kind: "set", bi_id: 2)
    client = FakeClient.new([ invoiced_estimate_row(1, 10), invoiced_estimate_row(2, 20), bi_row(3, 30) ])
    BiPortfolioSync.new(client: client).sync!

    estimate = (100 * 0.80 / 0.9885 * 600 * 0.1 / 1.1532).round(2)
    invoiced = (6_000 / 1.1532).round(2)
    free, forced, plain = BiAccount.order(:bi_id).to_a
    assert_equal [ estimate, "estimation", false ], [ free.arr.to_f, free.arr_source, free.arr_forced ]
    assert_equal invoiced, free.invoice_arr
    assert_equal [ invoiced, invoiced, "invoice", true ], [ forced.arr.to_f, forced.arr_billed.to_f, forced.arr_source, forced.arr_forced ]
    assert_match "Facturation réelle forcée", forced.arr_calculation["pricing_references"].join
    assert_not plain.arr_forcable?, "nothing invoiced, nothing to force"

    free.apply_arr_variant!(true)
    assert_equal [ invoiced, 0, true ], [ free.reload.arr.to_f, free.contracts_estimated, free.arr_forced ]
    free.apply_arr_variant!(false)
    assert_equal [ estimate, 1, false ], [ free.reload.arr.to_f, free.contracts_estimated, free.arr_forced ]
  end

  test "a contract signed before June takes its reference quarter's invoicing, any other stays with the engine" do
    travel_to Time.zone.local(2026, 10, 30, 12)
    reference = { "reference_primes" => 40_000.0, "reference_arr" => 4_000.0 }
    estimated = invoiced_estimate_row(1, 11).merge("risque" => "prevoyance", "contract_type" => "CompanyProvidentInsuranceInternalContract")
    client = FakeClient.new([ bi_row(1, 10, **reference), estimated, bi_row(2, 20, **reference) ])
    BiPortfolioSync.new(client: client).sync!

    mixed, invoiced = BiAccount.order(:bi_id).to_a
    health = (4_000 / 1.1532).round(2)
    assert_equal [ health, "invoice", 0, 1 ], [ invoiced.arr.to_f, invoiced.arr_source, invoiced.contracts_estimated, invoiced.arr_calculation["reference_contracts"] ]
    assert_equal "T1 2026 annualisé", invoiced.arr_source_label[:detail]
    assert_match "Facturation du T1 2026", invoiced.arr_source_label[:title]
    assert_no_match(/dernière période/, invoiced.arr_source_label[:title])

    assert_equal [ "mixed", health, 1, 1 ], [ mixed.arr_source, mixed.arr_billed.to_f, mixed.contracts_estimated, mixed.arr_calculation["reference_contracts"] ]
    assert_equal "T1 2026 annualisé + tarifs du contrat", mixed.arr_source_label[:detail]
    assert_match "Partie estimée", mixed.arr_source_label[:title]
    assert_not invoiced.arr_forcable?, "the reference quarter leaves nothing to force"
    assert mixed.arr_forcable?, "the estimated contract can still be forced"
  end

  test "a contract with no visible employee adds nothing beside a contract of the same risk at the reference quarter" do
    travel_to Time.zone.local(2026, 11, 2, 12)
    reference = { "reference_primes" => 40_000.0, "reference_arr" => 4_000.0 }
    empty = { "visible_employees" => 0, "effective_salaries" => 100 }
    provident = { "risque" => "prevoyance", "contract_type" => "CompanyProvidentInsuranceInternalContract" }
    client = FakeClient.new([
      bi_row(1, 10, **reference), bi_row(1, 11, **empty), bi_row(1, 12, **empty, "start_date" => "2027-01-01"),
      bi_row(1, 13), bi_row(1, 14, **empty, **provident),
      bi_row(2, 20, **empty)
    ])
    BiPortfolioSync.new(client: client).sync!

    group, alone = BiAccount.order(:bi_id).to_a
    health = (4_000 / 1.1532).round(2)
    visible = (100 * 0.80 / 0.9885 * 600 * 0.1 / 1.1532).round(2)
    signed = (100 * 0.80 * 600 * 0.1 / 1.1532).round(2)
    provident_signed = (100 * 0.95 * 600 * 0.1).round(2)
    assert_equal 5, group.contracts_count, "the left-out contract still counts as one of the account's contracts"
    assert_equal [ 1, 3 ], [ group.arr_calculation["covered_contracts"], group.contracts_estimated ]
    assert_equal (health + signed + visible).round(2), group.arr_sante.to_f, "a contract not in force yet, or with visibles, stays"
    assert_equal provident_signed, group.arr_prevoyance.to_f, "another risk stays"
    assert_match "1 contrat(s) sans salarié visible", group.arr_source_label[:title]

    assert_equal [ signed, 0 ], [ alone.arr.to_f, alone.arr_calculation["covered_contracts"] ], "no reference contract: the engine values it"
  end

  test "the reference quarter follows the calendar, and the query with it" do
    { [ 2027, 1, 1 ] => [ "T3 2026", "2026-07-01", "2026-09-30", 2026 ], [ 2027, 3, 31 ] => [ "T3 2026", "2026-07-01", "2026-09-30", 2026 ],
      [ 2027, 4, 1 ] => [ "T4 2026", "2026-10-01", "2026-12-31", 2026 ], [ 2027, 5, 31 ] => [ "T4 2026", "2026-10-01", "2026-12-31", 2026 ],
      [ 2027, 6, 1 ] => [ "T1 2027", "2027-01-01", "2027-03-31", 2027 ], [ 2027, 12, 31 ] => [ "T1 2027", "2027-01-01", "2027-03-31", 2027 ] }
      .each do |date, (label, first, last, year)|
      travel_to Time.find_zone("Europe/Paris").local(*date, 12) do
        sync = BiPortfolioSync.new(client: FakeClient.new([]))
        sql = sync.sql
        assert_equal label, sync.reference_quarter[:label], date.inspect
        assert_match "period BETWEEN DATE '#{first}' AND DATE '#{last}'", sql
        assert_match "signature_date < DATE '#{year}-06-01'", sql
        assert_match "i.end_date >= DATE '#{year}-01-01'", sql, "the engine reads the same year"
      end
    end
  end

  test "counts the contracts of a client still onboarding, and keeps the user pros each account is made of" do
    provident = { "contract_type" => "CompanyProvidentInsuranceInternalContract", "risque" => "prevoyance" }
    client = FakeClient.new([ bi_row(1, 10, "onboarding" => true, "user_pro_ids" => "7,8,9"),
                              bi_row(1, 11, "onboarding" => true, "user_pro_ids" => "7,8,9").merge(engine_row(11)).merge(provident),
                              bi_row(2, 20, "onboarding" => false, "user_pro_ids" => "12"),
                              bi_row(3, nil, "user_pro_ids" => "15") ])
    BiPortfolioSync.new(client: client).sync!

    onboarding = BiAccount.find_by!(bi_id: 1)
    assert_equal [ 2, 2, [ 7, 8, 9 ] ], [ onboarding.contracts_count, onboarding.onboarding_contracts_count, onboarding.user_pro_ids ]
    assert onboarding.onboarding?
    assert onboarding.arr.positive?, "valued by the engine like any other contract"
    assert_equal [ 1, 0, [ 12 ] ], BiAccount.find_by!(bi_id: 2).slice(:contracts_count, :onboarding_contracts_count, :user_pro_ids).values
    assert_equal [ 0, [ 15 ] ], BiAccount.find_by!(bi_id: 3).slice(:onboarding_contracts_count, :user_pro_ids).values
    assert_match "ic.subscription_status IN (4, 5) AND ic.operation_status = 0", client.sql
  end

  test "the BigQuery client refuses to run unconfigured" do
    error = assert_raises(BigQueryClient::QueryError) { BigQueryClient.new(credentials_json: nil, project_id: "p") }
    assert_match(/non configurée/, error.message)
  end
end
