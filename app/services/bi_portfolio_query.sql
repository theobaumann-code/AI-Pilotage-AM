-- One row per BI account: a company set, or a user pro that belongs to no set. Read by BiPortfolioSync.
-- Tables are read from the dataset BiPortfolioSync#sql fills in (e.g. `project.BI_EU`).
WITH
user_pros AS (
  SELECT id, social_name, siren, account_manager_administrator_id AS am_id, csm_administrator_id AS csm_id
  FROM %{dataset}.s_user_pros
  QUALIFY ROW_NUMBER() OVER (PARTITION BY id ORDER BY _PARTITIONTIME DESC) = 1
),
administrators AS (
  SELECT id, LOWER(TRIM(email)) AS email, TRIM(CONCAT(IFNULL(first_name, ''), ' ', IFNULL(last_name, ''))) AS name
  FROM %{dataset}.s_administrators
  QUALIFY ROW_NUMBER() OVER (PARTITION BY id ORDER BY _PARTITIONTIME DESC) = 1
),
company_sets AS (
  SELECT id, name
  FROM %{dataset}.s_company_sets
  QUALIFY ROW_NUMBER() OVER (PARTITION BY id ORDER BY _PARTITIONTIME DESC) = 1
),
-- A handful of user pros sit in several sets: keep the most recent membership.
memberships AS (
  SELECT user_pro_id, company_set_id
  FROM %{dataset}.s_company_setings
  QUALIFY ROW_NUMBER() OVER (PARTITION BY user_pro_id ORDER BY created_at DESC, id DESC) = 1
),
-- Every user pro mapped to its account: its company set if it has one, otherwise itself.
members AS (
  SELECT up.id AS user_pro_id, up.am_id, up.csm_id,
         IF(m.company_set_id IS NULL, 'user_pro', 'set') AS kind,
         IFNULL(m.company_set_id, up.id) AS account_id
  FROM user_pros up
  LEFT JOIN memberships m ON m.user_pro_id = up.id
),
-- The AM of a company set is the set's own "responsable AM" as the BO exposes it (groups_bo), resolved to
-- the administrator carrying that name among the set's user pros. A user pro outside any set uses its own AM.
set_am AS (
  SELECT g.group_id AS account_id, ANY_VALUE(mb.am_id) AS am_id
  FROM %{dataset}.groups_bo g
  JOIN members mb ON mb.kind = 'set' AND mb.account_id = g.group_id
  JOIN administrators a ON a.id = mb.am_id AND a.name = TRIM(g.account_manager)
  WHERE g.group_type = 'set'
  GROUP BY 1
),
-- The CSM is found the same way: the set's own "csm" in the BO, the user pro's own CSM outside any set.
set_csm AS (
  SELECT g.group_id AS account_id, ANY_VALUE(mb.csm_id) AS csm_id
  FROM %{dataset}.groups_bo g
  JOIN members mb ON mb.kind = 'set' AND mb.account_id = g.group_id
  JOIN administrators a ON a.id = mb.csm_id AND a.name = TRIM(g.csm)
  WHERE g.group_type = 'set'
  GROUP BY 1
),
account_am AS (
  SELECT mb.kind, mb.account_id, ANY_VALUE(IF(mb.kind = 'set', s.am_id, mb.am_id)) AS am_id,
         ANY_VALUE(IF(mb.kind = 'set', sc.csm_id, mb.csm_id)) AS csm_id, COUNT(*) AS user_pros_count,
         STRING_AGG(CAST(mb.user_pro_id AS STRING), ',' ORDER BY mb.user_pro_id) AS user_pro_ids
  FROM members mb
  LEFT JOIN set_am s ON mb.kind = 'set' AND s.account_id = mb.account_id
  LEFT JOIN set_csm sc ON mb.kind = 'set' AND sc.account_id = mb.account_id
  GROUP BY 1, 2
),
-- The contracts an account is made of: active, signed and sent to the insurer (subscription_status 5), and at an
-- ops stage where the client is actually handled - reviewed (2), onboarding (4), onboarded (3) or suspended (7) -
-- and the contracts of a client being onboarded: signed (4, in analysis, or 5) but not yet taken up by the ops
-- (operation_status 0), flagged `onboarding`. A client with none of them has no contract here, so it shows nowhere
-- in "Attribution portefeuille".
contracts AS (
  SELECT ic.id, ic.user_pro_id,
         IF(ic.type = 'CompanyHealthMutualInternalContract', 'sante', 'prevoyance') AS risque,
         IFNULL(ic.offer_kind, -1) != 3 AS standard,
         ic.operation_status = 0 AS onboarding
  FROM %{dataset}.internal_contracts ic
  WHERE ic.contract_status = 'Actif'
    AND ic.type IN ('CompanyHealthMutualInternalContract', 'CompanyProvidentInsuranceInternalContract')
    AND ((ic.subscription_status = 5 AND ic.operation_status IN (2, 3, 4, 7))
      OR (ic.subscription_status IN (4, 5) AND ic.operation_status = 0))
),
-- The ARR engine of SideCare Analytics, one row per active contract (see BiArrEstimateSql). AnalyticsArr chooses,
-- contract by contract and as Analytics does, between the invoiced ARR and the estimate.
%{arr_estimate_ctes},
-- A contract signed before June 1st of the reference quarter's year (BiPortfolioSync#reference_quarter) is worth that
-- quarter's invoicing, annualised, instead of the engine's choice. Read from the engine's invoice CTEs, untouched. The
-- three months must be covered by invoices (a quarterly one covers the three at once) and clean; any other contract
-- stays with the engine.
reference_invoices AS (
  SELECT * FROM est_selected_invoices
  WHERE period BETWEEN DATE '%{quarter_start}' AND DATE '%{quarter_end}'
    AND IFNULL(DATE_SUB(DATE_ADD(period, INTERVAL 1 DAY), INTERVAL CAST(ROUND(12 / annual_factor) AS INT64) MONTH) >= DATE '%{quarter_start}', TRUE)
),
reference_months AS (
  SELECT i.contract_id, COUNT(DISTINCT month) AS months
  FROM reference_invoices i,
       UNNEST(GENERATE_DATE_ARRAY(
         DATE_TRUNC(DATE_SUB(DATE_ADD(i.period, INTERVAL 1 DAY), INTERVAL CAST(ROUND(12 / i.annual_factor) AS INT64) MONTH), MONTH),
         DATE_TRUNC(i.period, MONTH), INTERVAL 1 MONTH)) month
  WHERE i.is_base_invoice AND i.annual_factor > 0
  GROUP BY 1
),
contract_reference AS (
  SELECT i.contract_id, SUM(i.amount) * 4 AS reference_primes, SUM(i.amount * i.total_commission_rate) * 4 AS reference_arr
  FROM reference_invoices i
  JOIN reference_months m ON m.contract_id = i.contract_id AND m.months = 3
  JOIN est_all_contracts ic ON ic.id = i.contract_id AND ic.signature_date < DATE '%{year}-06-01'
  GROUP BY 1
  HAVING LOGICAL_AND(i.full_period) AND SUM(i.amount * i.total_commission_rate) > 0
)
-- One row per account and contract (one row with no contract for an account without any); BiPortfolioSync adds the
-- contracts of an account up.
SELECT am.kind, am.account_id,
       IF(am.kind = 'set', cs.name, up.social_name) AS name,
       IF(am.kind = 'user_pro', up.siren, NULL) AS siren,
       am.user_pros_count, am.user_pro_ids,
       a.email AS am_email, a.name AS am_name, csm.email AS csm_email, csm.name AS csm_name,
       IFNULL(g.visible_employees_count, g.employees_count) AS employees_count,
       c.id AS account_contract_id, c.risque, c.standard, c.onboarding, e.*, r.reference_primes, r.reference_arr
FROM account_am am
LEFT JOIN administrators a ON a.id = am.am_id
LEFT JOIN administrators csm ON csm.id = am.csm_id
LEFT JOIN company_sets cs ON am.kind = 'set' AND cs.id = am.account_id
LEFT JOIN user_pros up ON am.kind = 'user_pro' AND up.id = am.account_id
LEFT JOIN %{dataset}.groups_bo g ON g.group_type = am.kind AND g.group_id = am.account_id
LEFT JOIN (
  SELECT c.*, mb.kind, mb.account_id FROM contracts c JOIN members mb ON mb.user_pro_id = c.user_pro_id
) c ON c.kind = am.kind AND c.account_id = am.account_id
LEFT JOIN contract_arr_engine e ON e.contract_id = c.id
LEFT JOIN contract_reference r ON r.contract_id = c.id
-- Only what the page can show: every account with an AM or a CSM, and unassigned accounts with a contract (the
-- "sans AM" and "sans CSM" lists keep the big enough ones).
WHERE am.am_id IS NOT NULL OR am.csm_id IS NOT NULL OR c.id IS NOT NULL
