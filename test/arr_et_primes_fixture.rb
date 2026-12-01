# Analytics' "ARR et primes" rollup (admin-stats?view=arr) for two sales and their deals, and the BI context of its
# contracts - shared by the ArrEtPrimes tests and the page's.
module ArrEtPrimesFixture
  HEALTH = "CompanyHealthMutualInternalContract".freeze
  PROVIDENT = "CompanyProvidentInsuranceInternalContract".freeze

  def self.payload
    {
      "sales" => [ { "salesName" => "Anna Rossin", "teamGroup" => "Outbound" }, { "salesName" => "Bob Inbound", "teamGroup" => "Inbound" } ],
      "rollup" => {
        "bySales" => [
          { "salesName" => "Anna Rossin", "deals" => [
            { "groupId" => 10, "groupType" => "set", "groupName" => "Groupe Alpha", "socialName" => "Alpha SAS", "salariesCount" => 120,
              "source" => "mixed", "calculationConfidence" => "high", "confidenceShares" => { "very_high" => 0.4, "high" => 0.6 },
              "proSignatureDate" => "2026-02-10", "pricingReferences" => [ "Tarifs du contrat" ] },
            { "groupId" => 30, "groupType" => "user_pro", "groupName" => nil, "socialName" => "Sans Prix", "salariesCount" => 5,
              "source" => "estimation", "calculationConfidence" => "very_low", "proSignatureDate" => "2026-05-01" }
          ] },
          { "salesName" => "Bob Inbound", "deals" => [
            { "groupId" => 77, "groupType" => "user_pro", "groupName" => nil, "socialName" => "Jean TNS", "salariesCount" => 1,
              "source" => "invoice", "calculationConfidence" => "very_high", "proSignatureDate" => "2026-03-01" }
          ] },
          { "salesName" => "Hors équipe", "deals" => [ { "groupId" => 99, "groupType" => "user_pro", "socialName" => "Ignoré" } ] }
        ],
        "byContract" => [
          contract(1, 11, "Anna Rossin", HEALTH, primes: 11_532, arr: 1_153.2, factured_primes: 11_532, factured_arr: 1_153.2,
                   source: "invoice", salaries: 80, visibles: 70, types: [ "Santé" ]),
          contract(2, 12, "Anna Rossin", PROVIDENT, primes: 5_000, arr: 500, source: "estimation", details: [ "fee" ],
                   salaries: 40, visibles: 10, types: [ "Prévoyance" ]),
          contract(3, 30, "Anna Rossin", PROVIDENT, primes: 0, arr: 0, source: "estimation", details: [ "none" ], group: [ 30, "user_pro" ],
                   salaries: 5, visibles: 0, types: [ "Prévoyance" ]),
          contract(4, 77, "Bob Inbound", "CompanyTnsHealthMutualIndividualContract", primes: 1_200, arr: 120, source: "invoice",
                   group: [ 77, "user_pro" ], salaries: 1, visibles: 1, types: [ "TNS Mutuelle" ], signature: "2026-04-01"),
          contract(5, 99, "Hors équipe", HEALTH, primes: 999, arr: 99, source: "invoice", group: [ 99, "user_pro" ])
        ]
      }
    }
  end

  def self.contract(id, user_pro, sales, type, primes:, arr:, source:, factured_primes: 0, factured_arr: 0, details: [], group: [ 10, "set" ],
                    salaries: 0, visibles: 0, types: [], signature: "2026-02-10")
    { "contractId" => id, "userProId" => user_pro, "salesName" => sales, "contractType" => type, "groupId" => group[0],
      "groupType" => group[1], "groupName" => (group[1] == "set" ? "Groupe Alpha" : nil), "socialName" => "Alpha SAS",
      "bankingActor" => (type == HEALTH ? "Alan" : "AXA"), "premiumBasis" => "TTC", "primesAnnualisees" => primes, "arr" => arr,
      "estimatedPrimes" => primes, "estimatedArr" => arr, "facturedPrimes" => factured_primes, "facturedArr" => factured_arr,
      "source" => source, "sourceDetails" => details, "salariesCount" => salaries, "visibleEmployees" => visibles, "types" => types,
      "proSignatureDate" => signature }
  end

  CONTEXT = ArrDealContext::Result.new(
    start_dates: { 1 => "2026-03-01", 2 => "2026-07-01", 3 => "2026-06-01", 5 => "2026-01-01" },
    am_names: { 11 => "Claire AM", 12 => "Claire AM", 30 => "Paul AM", 99 => "Zoé AM" },
    # Groupe Alpha: 56 of its 70 visibles affiliated in health (80%), 5 of its 10 in provident (50%).
    affiliates: { 1 => 56, 2 => 5, 3 => 0, 5 => 1 }
  )
end
