require "test_helper"
require_relative "../arr_et_primes_fixture"

# "ARR et primes > Détail par deal" rebuilt from Analytics' rollup: the deals of the sales of the team, their amounts
# summed from their contracts on the HT or TTC basis, narrowed by date d'effet, with their Responsable AM.
class ArrEtPrimesTest < ActiveSupport::TestCase
  include ArrEtPrimesFixture

  def build(**options)
    ArrEtPrimes.new(ArrEtPrimesFixture.payload, year: 2026, health_tsa_rate: 0.1532, context: CONTEXT, **options)
  end

  def deal(arr, name)
    arr.deals.find { |d| d.name == name }
  end

  test "keeps the deals of the sales Analytics lists, health premiums net of TSA on the HT basis" do
    arr = build
    assert_equal [ "Groupe Alpha", "Sans Prix", "Jean TNS" ], arr.deals.map(&:name)
    alpha = deal(arr, "Groupe Alpha")
    assert_in_delta 10_000 + 5_000, alpha.primes, 0.01
    assert_in_delta 1_000 + 500, alpha.arr, 0.01
    assert_in_delta 1_000, alpha.factured_arr, 0.01
    assert_in_delta 0.1, alpha.commission_rate, 1e-9
    assert_equal [ "Prévoyance", "Santé" ], alpha.types
    assert_equal "AXA / Alan", alpha.banking_actor
    assert_equal "mixed", alpha.source
    assert_equal 120, alpha.salaries_count, "the deal's own signed headcount, as Analytics keeps it"
    assert_equal 80, alpha.visible_employees
  end

  test "the TTC basis keeps the invoiced amounts, and years before 2026 use the former TSA" do
    assert_in_delta 11_532 + 5_000, deal(build(basis: "TTC"), "Groupe Alpha").primes, 0.01
    before = ArrEtPrimes.new(ArrEtPrimesFixture.payload, year: 2025, health_tsa_rate: 0.1532, context: CONTEXT)
    assert_in_delta 11_532 / 1.1327 + 5_000, deal(before, "Groupe Alpha").primes, 0.01
  end

  test "narrows the deals to the sales of a team" do
    arr = build(team: "Inbound")
    assert_equal [ "Jean TNS" ], arr.deals.map(&:name)
    assert_equal %w[Inbound Outbound], arr.teams
    assert_equal 3, build(team: "Inconnue").deals.size, "an unknown team shows every team"
  end

  test "adds the date d'effet and the Responsable AM, none for a TNS contract" do
    arr = build
    alpha = deal(arr, "Groupe Alpha")
    assert_equal "2026-03-01", alpha.date_effet, "the earliest of its contracts"
    assert_equal "Claire AM", alpha.am
    tns = deal(arr, "Jean TNS")
    assert_equal "2026-04-01", tns.date_effet
    assert_nil tns.am
  end

  test "a date d'effet range keeps only the contracts taking effect in it" do
    arr = build(date_from: Date.new(2026, 6, 1), date_to: Date.new(2026, 12, 31))
    assert_equal [ "Groupe Alpha", "Sans Prix" ], arr.deals.map(&:name)
    alpha = deal(arr, "Groupe Alpha")
    assert_in_delta 5_000, alpha.primes, 0.01
    assert_equal [ "Prévoyance" ], alpha.types
    assert_equal "estimation", alpha.source
    assert_equal 40, alpha.salaries_count, "the employees of the contracts left"
    assert_equal "2026-07-01", alpha.date_effet

    assert_equal [ "Groupe Alpha", "Jean TNS" ], build(date_to: Date.new(2026, 4, 30)).deals.map(&:name)
    assert_empty build(date_from: Date.new(2027, 1, 1)).deals
  end

  test "a deal without any price is unestimable: no premiums, ARR or rate" do
    sans_prix = deal(build, "Sans Prix")
    assert sans_prix.unestimable?
    assert_nil sans_prix.metric(:arr)
    assert_equal "Non estimable", sans_prix.compact_source
    assert_nil sans_prix.reliability
  end

  test "search, numeric filters and totals as in Analytics" do
    deals = build.deals
    assert_equal [ "Groupe Alpha" ], ArrEtPrimes.search(deals, "claire").map(&:name)
    assert_equal [ "Jean TNS" ], ArrEtPrimes.search(deals, "77").map(&:name)
    assert_equal [ "Groupe Alpha" ], ArrEtPrimes.filter_metrics(deals, arr: [ 1_000.0, nil ]).map(&:name)
    # Taux de visibles: Groupe Alpha 80 / 120, Jean TNS 1 / 1, Sans Prix 0 / 5.
    assert_in_delta 80.0 / 120, deal(build, "Groupe Alpha").visibility_rate, 1e-9
    assert_equal [ "Jean TNS" ], ArrEtPrimes.filter_metrics(deals, visibility_rate: [ 100.0, nil ]).map(&:name)
    assert_equal [ "Groupe Alpha", "Sans Prix" ], ArrEtPrimes.filter_metrics(deals, visibility_rate: [ nil, 70.0 ]).map(&:name)

    tns = 120 / 1.1532 # a TNS health contract is net of TSA too on the HT basis, as in Analytics
    assert_in_delta 1_500 + tns, deals.sum(&:arr), 0.01
    breakdown = ArrEtPrimes.reliability_breakdown(deals).to_h
    assert_in_delta (1_500 * 0.4 + tns) / (1_500 + tns), breakdown["very_high"], 1e-9
    assert_in_delta 1_500 * 0.6 / (1_500 + tns), breakdown["high"], 1e-9
  end

  test "the taux d'affiliation is affiliés / visibles, per risk and in all; none for a TNS deal or without visibles" do
    arr = build
    alpha = deal(arr, "Groupe Alpha")
    assert_in_delta 56.0 / 70, alpha.affiliation_rate("Santé"), 1e-9
    assert_in_delta 5.0 / 10, alpha.affiliation_rate("Prévoyance"), 1e-9
    assert_in_delta 61.0 / 80, alpha.affiliation_rate, 1e-9
    assert_in_delta 76.25, alpha.metric(:affiliation_rate), 1e-9
    assert_nil deal(arr, "Sans Prix").affiliation_rate, "no visible employee"
    assert_nil deal(arr, "Jean TNS").affiliation_rate
    assert_equal [ "Groupe Alpha" ], ArrEtPrimes.filter_metrics(arr.deals, affiliation_rate: [ 70.0, 80.0 ]).map(&:name)

    without_context = ArrEtPrimes.new(ArrEtPrimesFixture.payload, year: 2026, health_tsa_rate: 0.1532)
    assert_nil deal(without_context, "Groupe Alpha").affiliation_rate, "unknown when the BI could not be read"
  end

  test "filters by Responsable AM, Sans AM for the deals without one" do
    deals = build.deals
    assert_equal [ ArrEtPrimes::NO_AM, "Claire AM", "Paul AM" ], ArrEtPrimes.am_options(deals)
    assert_equal [ "Groupe Alpha" ], ArrEtPrimes.filter_ams(deals, [ "Claire AM" ]).map(&:name)
    assert_equal [ "Jean TNS" ], ArrEtPrimes.filter_ams(deals, [ ArrEtPrimes::NO_AM ]).map(&:name)
    assert_equal [ "Sans Prix", "Jean TNS" ], ArrEtPrimes.filter_ams(deals, [ "Paul AM", ArrEtPrimes::NO_AM ]).map(&:name)
    assert_equal 3, ArrEtPrimes.filter_ams(deals, []).size
  end

  test "key figures: big accounts without AM, accounts with one, average taux d'affiliation" do
    make = ->(name, arr, ams, affiliation, type: "CompanyHealthMutualInternalContract", details: [ "fee" ]) do
      ArrEtPrimes::Deal.new(group_name: name, arr: arr, am_names: ams, affiliation: affiliation, contract_type: type,
                            source: "estimation", source_details: details)
    end
    deals = [
      make.call("Gros sans AM", 8_000, [], { "Santé" => [ 9, 10 ] }),
      make.call("Gros avec AM", 9_000, [ "Claire AM" ], { "Santé" => [ 1, 10 ], "Prévoyance" => [ 15, 20 ] }),
      make.call("Petit sans AM", 4_000, [], {}),
      make.call("Seuil", 5_000, [], {}),
      make.call("Sans prix", 0, [], {}, details: [ "none" ]),
      make.call("TNS", 6_000, [], {}, type: "CompanyTnsHealthMutualIndividualContract")
    ]
    figures = ArrEtPrimes.key_figures(deals)
    assert_equal 1, figures[:big_without_am], "over 5 000€ only, TNS aside"
    assert_equal 1, figures[:with_am]
    assert_in_delta 10.0 / 20, figures[:affiliation]["Santé"], 1e-9
    assert_in_delta 15.0 / 20, figures[:affiliation]["Prévoyance"], 1e-9
    assert_in_delta 25.0 / 40, figures[:affiliation]["Total"], 1e-9
    assert_nil ArrEtPrimes.key_figures([])[:affiliation]["Total"]
  end

  test "lists the collective contracts and their user pros for the BI context" do
    ids = ArrEtPrimes.context_ids(ArrEtPrimesFixture.payload)
    assert_equal [ 1, 2, 3, 5 ], ids[:contract_ids]
    assert_equal [ 11, 12, 30, 99 ], ids[:user_pro_ids]
  end

  test "the ARR retained for the groups of a deal's BO records, every sales and risk of each group, as KAM Éligible reads it" do
    payload = ArrEtPrimesFixture.payload
    payload["rollup"]["byContract"] << ArrEtPrimesFixture.contract(6, 13, "Hors équipe", ArrEtPrimesFixture::HEALTH, primes: 1_153.2,
                                                                   arr: 115.32, source: "invoice")
    arr = ArrEtPrimes.group_arr(payload, [ 12 ], year: 2026, health_tsa_rate: 0.1532)
    assert_in_delta 1_000 + 100, arr.sante, 0.01, "health ARR net of TSA, the contract of another sales in the group included"
    assert_in_delta 500, arr.prevoyance, 0.01
    assert_in_delta 1_600, arr.total, 0.01
    assert arr.retained?
    assert_equal 2026, arr.retained_year
    assert_nil ArrEtPrimes.group_arr(payload, [ 404 ], year: 2026, health_tsa_rate: 0.1532), "no contract signed in the year"
    assert_nil ArrEtPrimes.group_arr(payload, [], year: 2026, health_tsa_rate: 0.1532)
  end
end
