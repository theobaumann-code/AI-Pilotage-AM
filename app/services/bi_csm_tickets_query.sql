-- Zendesk tickets of the CSM teams: one "Entrant" row per ticket (at its creation date) and one "Sortant" row per
-- solved ticket (at its resolution date). Read by CsmTicketStatsSync.
-- This is the "bi_zendesk" data source of the Looker Studio report "BI - CSM" (same CTEs, filters, teams and
-- definitions; columns no page uses left out), so that "Dashboard CSM" and its sub-pages show the report's figures.
-- Tables are read from the dataset CsmTicketStatsSync#sql fills in (e.g. `project.BI_EU`), with Kernel#format: a
-- literal percent sign is doubled.
WITH dedup AS (
  SELECT * EXCEPT (rn) FROM (
    SELECT
      t.*,
      ROW_NUMBER() OVER (
        PARTITION BY t.id
        ORDER BY (TRIM(IFNULL(t.csm, '')) = ''), IFNULL(t.account_manager, '') LIKE 'zz_%%'
      ) AS rn
    FROM %{dataset}.zendesk_tickets t
    WHERE t.status != 'deleted')
  WHERE rn = 1),

metrics AS (
  SELECT
    ticket_id,
    solved_at,
    SAFE_CAST(JSON_VALUE(full_resolution_time_in_minutes, '$.business') AS FLOAT64) AS resolution_ouvre_min,
    SAFE_CAST(JSON_VALUE(reply_time_in_minutes, '$.business') AS FLOAT64) AS premiere_reponse_ouvre_min,
    reopens, replies, group_stations, assignee_stations
  FROM (
    SELECT ticket_id, solved_at, reply_time_in_minutes, full_resolution_time_in_minutes,
           reopens, replies, group_stations, assignee_stations, updated_at, 1 AS priorite
    FROM %{dataset}.ticket_metrics
    UNION ALL
    SELECT ticket_id, solved_at, reply_time_in_minutes, full_resolution_time_in_minutes,
           reopens, replies, group_stations, assignee_stations, updated_at, 2
    FROM %{dataset}.zd_ticket_metrics
    UNION ALL
    SELECT ticket_id, solved_at, reply_time_in_minutes, full_resolution_time_in_minutes,
           reopens, replies, group_stations, assignee_stations, updated_at, 3
    FROM %{dataset}.z_ticket_metrics)
  QUALIFY ROW_NUMBER() OVER (PARTITION BY ticket_id ORDER BY priorite DESC, updated_at DESC) = 1),

champs AS (
  SELECT
    id,
    COALESCE(
      (SELECT JSON_VALUE(f, '$.value') FROM UNNEST(JSON_QUERY_ARRAY(custom_fields)) f
        WHERE JSON_VALUE(f, '$.id') = '8107245863324'),
      (SELECT JSON_VALUE(f, '$.value') FROM UNNEST(JSON_QUERY_ARRAY(custom_fields)) f
        WHERE JSON_VALUE(f, '$.id') = '19523011088028'),
      (SELECT JSON_VALUE(f, '$.value') FROM UNNEST(JSON_QUERY_ARRAY(custom_fields)) f
        WHERE JSON_VALUE(f, '$.id') = '19523058967452')) AS cause_racine
  FROM %{dataset}.z_tickets),

base AS (
  SELECT
    t.id,
    DATE(t.created_at, 'Europe/Paris') AS date_creation,
    t.status,
    t.status IN ('new', 'open', 'pending', 'hold') AS en_stock,
    COALESCE(NULLIF(TRIM(t.assignee_name), ''), 'Non assigné') AS agent,
    t.organization_id,
    t.organization_name,
    t.score_clean,
    IF(t.status IN ('solved', 'closed'),
       DATE(COALESCE(m.solved_at, t.updated_at), 'Europe/Paris'), NULL) AS date_sortie,
    m.resolution_ouvre_min,
    m.premiere_reponse_ouvre_min,
    m.reopens,
    m.replies,
    m.group_stations,
    m.assignee_stations,
    t.requester_id,
    m.reopens IS NOT NULL AS a_metriques,
    -- jours ouvrés sans aucune mise à jour du ticket (dernière mise à jour Zendesk), pour les tickets en stock
    IF(t.status IN ('new', 'open', 'pending', 'hold'),
       DATE_DIFF(DATE_TRUNC(CURRENT_DATE('Europe/Paris'), WEEK(MONDAY)),
                 DATE_TRUNC(DATE(t.updated_at, 'Europe/Paris'), WEEK(MONDAY)), WEEK(MONDAY)) * 5
       + LEAST(MOD(EXTRACT(DAYOFWEEK FROM CURRENT_DATE('Europe/Paris')) + 5, 7), 5)
       - LEAST(MOD(EXTRACT(DAYOFWEEK FROM DATE(t.updated_at, 'Europe/Paris')) + 5, 7), 5),
       CAST(NULL AS INT64)) AS j_sans_maj_stock,
    -- jours ouvrés (lundi-vendredi) entre la création et aujourd'hui, pour les tickets en stock
    IF(t.status IN ('new', 'open', 'pending', 'hold'),
       DATE_DIFF(DATE_TRUNC(CURRENT_DATE('Europe/Paris'), WEEK(MONDAY)),
                 DATE_TRUNC(DATE(t.created_at, 'Europe/Paris'), WEEK(MONDAY)), WEEK(MONDAY)) * 5
       + LEAST(MOD(EXTRACT(DAYOFWEEK FROM CURRENT_DATE('Europe/Paris')) + 5, 7), 5)
       - LEAST(MOD(EXTRACT(DAYOFWEEK FROM DATE(t.created_at, 'Europe/Paris')) + 5, 7), 5),
       CAST(NULL AS INT64)) AS age_ouvres_stock,
    c.cause_racine
  FROM dedup t
  LEFT JOIN metrics m ON m.ticket_id = t.id
  LEFT JOIN champs c ON c.id = t.id
  WHERE t.group_name IN ('CSM Junior', 'CSM Senior')
    AND NULLIF(TRIM(t.assignee_name), '') IS NOT NULL
    -- agents exclus (gestionnaires et équipe cotisations) ; comparaison sans accents ni majuscules
    AND NOT IFNULL(
      REGEXP_REPLACE(NORMALIZE(LOWER(TRIM(t.assignee_name)), NFD), r'\pM', '') IN UNNEST([
        'melody essama', 'matthias boyer', 'marcelle madzou', 'loris messina', 'ke toure',
        'jonathan sitina', 'igor piedelievre', 'helene voeung', 'fathia zemri',
        'emilia evmourzaeva', 'emila evmourzaeva', 'astrid sanchez payet', 'assia zeghli',
        'arthur sahaghian', 'anais hamraoui']),
      FALSE)),

-- organisation du demandeur (sert quand le ticket n'a pas d'organisation)
clients AS (
  SELECT u.id AS user_id, o.name AS org_name
  FROM %{dataset}.z_users u
  JOIN %{dataset}.z_organizations o ON o.id = u.organization_id),

-- nombre de réponses publiques d'agents par ticket d'après les commentaires (sert quand la métrique
-- "replies" de Zendesk n'existe pas, c'est-à-dire avant juin 2026)
reponses AS (
  SELECT cm.ticket_id, COUNTIF(cm.public) AS nb_rep_commentaires
  FROM %{dataset}.z_ticket_comments cm
  JOIN %{dataset}.z_users u ON u.id = cm.author_id
  WHERE u.role IN ('agent', 'admin') AND cm.created_at >= '2025-01-01'
  GROUP BY cm.ticket_id),

-- équipe définie par la personne (et non par le groupe du ticket) : liste des CSM seniors, les autres sont juniors
base_n AS (
  SELECT
    b.* EXCEPT (organization_name),
    -- client : organisation du ticket, sinon celle du demandeur (seulement si le ticket n'a aucune organisation)
    COALESCE(NULLIF(TRIM(b.organization_name), ''), IF(b.organization_id IS NULL, cl.org_name, NULL)) AS organization_name,
    IF(REGEXP_REPLACE(NORMALIZE(LOWER(TRIM(b.agent)), NFD), r'\pM', '') IN UNNEST([
         'zakariaa jirrari', 'reine-themis', 'thomas allot', 'julie blahic', 'nasreen beghdadi',
         'sarra bachar', 'louis billard', 'theo baumann', 'antoine reby', 'roxane nembrot']),
       'CSM Senior', 'CSM Junior') AS group_name,
    -- ticket traité = au moins une réponse publique d'un agent
    IF(b.a_metriques, IFNULL(b.replies, 0) > 0, IFNULL(r.nb_rep_commentaires, 0) > 0) AS a_reponse
  FROM base b
  LEFT JOIN reponses r ON r.ticket_id = b.id
  LEFT JOIN clients cl ON cl.user_id = b.requester_id)

-- une ligne "Entrant" par ticket (à sa date de création)
SELECT
  'Entrant' AS evenement,
  date_creation AS jour,
  id AS ticket_id,
  status,
  group_name AS equipe,
  agent,
  organization_name AS organisation,
  cause_racine,
  LOWER(IFNULL(organization_name, '')) LIKE 'sidecare%%' AS client_interne,
  a_reponse AS entrant,
  FALSE AS sortant,
  en_stock,
  FALSE AS avis_positif,
  FALSE AS avis_negatif,
  FALSE AS avec_metriques,
  FALSE AS reouvert,
  0 AS nb_reponses,
  FALSE AS transfert_equipe,
  FALSE AS fcr,
  CAST(NULL AS FLOAT64) AS resolution_ouvre_h,
  IF(a_reponse, premiere_reponse_ouvre_min / 60, CAST(NULL AS FLOAT64)) AS premiere_reponse_ouvre_h,
  IF(en_stock, date_creation, CAST(NULL AS DATE)) AS date_creation_stock,
  j_sans_maj_stock,
  age_ouvres_stock
FROM base_n

UNION ALL

-- une ligne "Sortant" par ticket résolu (à sa date de résolution)
SELECT
  'Sortant',
  date_sortie,
  id,
  status,
  group_name,
  agent,
  organization_name,
  cause_racine,
  LOWER(IFNULL(organization_name, '')) LIKE 'sidecare%%',
  FALSE,
  TRUE,
  FALSE,
  IFNULL(score_clean = 'good', FALSE),
  IFNULL(score_clean = 'bad', FALSE),
  a_metriques,
  IFNULL(reopens > 0, FALSE),
  IFNULL(replies, 0),
  IFNULL(group_stations > 1, FALSE),
  a_metriques AND IFNULL(replies, 0) <= 1 AND IFNULL(reopens, 0) = 0 AND IFNULL(group_stations, 1) <= 1,
  IF(resolution_ouvre_min > 0, resolution_ouvre_min / 60, NULL),
  CAST(NULL AS FLOAT64),
  CAST(NULL AS DATE),
  CAST(NULL AS INT64),
  CAST(NULL AS INT64)
FROM base_n
WHERE date_sortie IS NOT NULL AND a_reponse
