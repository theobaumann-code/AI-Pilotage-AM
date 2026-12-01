WITH live AS (%{inputs}),
memberships AS (
  SELECT user_pro_id, company_set_id
  FROM %{dataset}.s_company_setings
  QUALIFY ROW_NUMBER() OVER (PARTITION BY user_pro_id ORDER BY created_at DESC, id DESC) = 1
),
q1_entries AS (
  SELECT e.internal_contract_id AS contract_id, e.purpose,
         SUM(e.price * e.quantity * IFNULL(e.total_commission_rate, 0)) AS commission
  FROM %{dataset}.invoice_entries e
  WHERE e.purpose IN ('Facture réelle', 'Facture factice')
    AND e.invoice_start_date BETWEEN '2026-01-01' AND '2026-03-31'
    AND e.internal_contract_id IN (SELECT contract_id FROM live WHERE internal)
  GROUP BY 1, 2
),
q1_arr AS (
  SELECT contract_id, ARRAY_AGG(commission ORDER BY purpose = 'Facture réelle' DESC LIMIT 1)[OFFSET(0)] * 4 AS arr
  FROM q1_entries GROUP BY 1
)
SELECT l.id, IF(m.company_set_id IS NULL, 'user_pro', 'set') AS account_kind,
       IFNULL(m.company_set_id, l.user_pro_id) AS account_bi_id,
       IF(l.internal, q.arr / IF(l.product_type IN (1, 4), 1 + %{health_tsa_rate}, 1), NULL) AS contract_arr
FROM live l
LEFT JOIN memberships m ON m.user_pro_id = l.user_pro_id
LEFT JOIN q1_arr q ON l.internal AND q.contract_id = l.contract_id
