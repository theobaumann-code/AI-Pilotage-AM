# Pilotage NRR - SideCare

Application Rails 8.1 / Ruby 3.3.14 / PostgreSQL.

## Résiliations en attente - vision en direct

La rubrique est réservée aux administrateurs. « Connecter MCP SideCare » ouvre
l'autorisation du BO avec une connexion OAuth dédiée à Pilotage AM, limitée à
`mcp:read`. Elle utilise PKCE et un état temporaire lié à l'administrateur. Les
jetons sont chiffrés dans PostgreSQL avec une clé dérivée du `SECRET_KEY_BASE`
de l'application et renouvelés sous verrou pour gérer leur rotation. Aucun
secret MCP supplémentaire n'est à configurer sur Scalingo.

Après déploiement et migration, lancer « Synchroniser la BI » une fois pour
initialiser le repère de fraîcheur, puis connecter SideCare depuis la rubrique.
Les statuts BO sont relus à l'ouverture et chaque minute tant que la page est
visible ; « Actualiser maintenant » contourne le cache d'une minute. Les filtres
et le tri restent dans l'URL. Le MCP lit toutes les pages et tous les statuts
depuis le dernier jour présent dans le miroir BI : une lettre signée ou annulée
disparaît, une nouvelle lettre en attente rejoint la liste.

Le rattachement aux company sets, l'AM et l'ARR restent issus de la BI. Seuls
les comptes importés ayant un AM sont affichés. L'ARR d'un nouveau contrat est
calculé avec la même base T1 2026 annualisée, nette de TSA en santé. Une lecture
MCP incomplète ou une BI de plus de 92 jours laisse le dernier import visible
avec un message « Direct indisponible » et sans horodatage de direct.
« Déconnecter » supprime les jetons locaux ; une révocation globale du grant
se fait dans le BO. La connexion MCP de Codex reste indépendante.

Le BO limite les adresses HTTPS de retour autorisées. Si le callback
`https://ai-pilotage-am.osc-fr1.scalingo.io/sidecare_mcp_connection/callback`
n'est pas encore autorisé, connecter le compte depuis le poste administrateur :

```sh
python3 script/connect_sidecare_mcp.py
```

Le script ouvre un callback sur `127.0.0.1:8797`, affiche l'autorisation à ouvrir
dans le navigateur BO, puis transmet le grant uniquement à `ai-pilotage-am`
via la CLI Scalingo authentifiée. Rails le chiffre avec sa propre clé. Les
fichiers temporaires privés sont supprimés à la fin et aucun jeton n'est affiché.
Le renouvellement automatique fonctionne ensuite sans ce poste.

## Export des augmentations vers Analytics

`GET /api/internal/renewal-uplifts?campaign_year=2026` expose uniquement les
produits au statut **Augmenté**, avec leur taux négocié en pourcentage et les
champs de rapprochement entreprise / risque / collège / assureur. La campagne
doit correspondre à `AppSetting.annee_en_cours` ; les tarifs visent l’année
suivante. Aucun compte utilisateur ni ARR individuel n’est exporté.

Avec `include_in_progress=true`, les lignes confirmées restent dans `rows` ;
les produits **En cours** sont exportés séparément dans `inProgressRows` pour
la projection. `weighting` donne les ARR et gains agrégés par statut du tableau
NRR non filtré, afin d’expliquer sa moyenne sur une base constante. Les autres
statuts ne sont jamais exportés sous forme de lignes de contrat. L’export
sans ce paramètre conserve son format et son périmètre initiaux.

La route utilise un jeton dédié `ANALYTICS_RENEWAL_UPLIFTS_TOKEN`, configuré
uniquement sur Scalingo et transmis par Analytics dans l’en-tête Bearer.
Sans jeton configuré ou valide, elle répond 401. Elle ne permet aucune écriture.

## Date rdv d’onboarding depuis Google Agenda

`OnboardingRdvSyncJob` (toutes les heures, 8h-19h en semaine, voir `config/recurring.yml`)
lit l’agenda Google du sales de chaque carte « Onboarding en cours » et renseigne sa
« Date rdv » à partir d’une réunion intitulée « Onboarding [client] ». Le sales est
retrouvé par son nom (propriétaires HubSpot, puis comptes de l’app).

- La date n’est remplie qu’en l’absence de doute : une seule journée de réunion pour
  la carte, et une réunion qui ne peut correspondre à aucune autre carte du sales.
  Sinon elle reste « À compléter » à la main.
- Une date saisie à la main n’est jamais modifiée. Une date lue dans l’agenda (badge
  « via Google Agenda ») suit la réunion si elle est déplacée, jusqu’à « Onboarding fait ».

Configuration (une fois) :

1. Dans la console d’administration Google Workspace, Sécurité › Contrôle des API ›
   Délégation au niveau du domaine, autoriser l’ID client du compte de service avec le
   scope `https://www.googleapis.com/auth/calendar.events.readonly`.
2. Sur Scalingo, `GOOGLE_CALENDAR_CREDENTIALS_JSON` (clé JSON du compte de service).
   À défaut, celle de `GOOGLE_SHEETS_CREDENTIALS_JSON` est utilisée. Sans identifiants,
   le job ne fait rien.

## Connexion Google SSO

Le SSO Google utilise Devise et OmniAuth. Il retrouve le compte AM existant par
son adresse Google vérifiée. Le compte doit être actif et appartenir au Google
Workspace autorisé. Aucun compte n’est créé automatiquement ; les portefeuilles
et les droits administrateur existants sont conservés. Google est le seul moyen
de connexion ; les formulaires et la route de
connexion par mot de passe sont supprimés, ainsi que la stratégie Devise associée.

### Configuration Scalingo / Google Cloud

1. Utiliser le client dédié « SideCare Pilotage AM », de type « Application Web »,
   dans le projet Google Cloud `dogwood-method-256009`. Son identifiant est
   `26577008682-fgbvemqkplm21hmub9ck9ob0l8qafhu2.apps.googleusercontent.com`.
   Il autorise uniquement cette redirection :
   `https://ai-pilotage-am.osc-fr1.scalingo.io/users/auth/google_oauth2/callback`.
2. Configurer `AUTH_GOOGLE_ID` et `AUTH_GOOGLE_SECRET` sur Scalingo, puis redémarrer
   l’application. Ces noms reprennent ceux d’ai-finance-auto. Ne jamais committer
   les valeurs. Rails utilise son `SECRET_KEY_BASE` existant pour les sessions ;
   `AUTH_SECRET` d’auto-finance n’est pas nécessaire.
3. `AUTH_ALLOWED_DOMAIN` vaut `sidecare.com` par défaut. La réponse Google est
   contrôlée côté serveur (domaine Workspace et adresse vérifiée). Toute adresse
   vérifiée de ce domaine peut se connecter : à sa première connexion, un compte
   inconnu est créé en « Lecteur » sans rôle (nom repris de Google), qu’un admin
   peut ensuite promouvoir dans « Gestion des droits ». Un compte désactivé n’est
   jamais recréé et reste refusé.
4. Facultatif : `AUTH_ALLOWED_EMAILS`, liste séparée par des virgules, restreint
   davantage l’accès (comptes existants comme créations de lecteurs). Si elle est
   absente ou vide, tout le domaine est autorisé. La liste Finance n’est pas recopiée.
5. Vérifier que chaque compte AM porte exactement son adresse Google principale.

Sans les deux identifiants OAuth, la connexion reste indisponible avec un message
explicite. Configurer et vérifier le client Google avant de déployer cette version.
Aucune migration de base de données n’est requise. Les anciennes sessions sont
invalidées : les utilisateurs doivent se reconnecter avec Google.
Le flux demande uniquement `openid,email,profile`, sans accès Drive/Gmail ni
stockage de jeton Google. Le démarrage utilise un POST protégé contre les CSRF ;
OmniAuth contrôle le paramètre OAuth `state` au retour.

### Validation

```sh
bundle install
RAILS_ENV=test bin/rails db:test:prepare
bin/rails test test/integration/google_sso_test.rb
bin/rails test
```

Les tests SSO utilisent des réponses Google simulées, sans vrais identifiants.
Après déploiement, vérifier avec un compte AM autorisé, un compte non autorisé,
et la déconnexion. L’aller-retour Google réel nécessite la configuration OAuth.

## Estimation de l'ARR des upsells

Les upsells ne reposent plus sur un montant fixe par salarié. L'application
normalise le SIRET/SIREN des produits existants du client, le rattache au BO via
Bonus Tracker, puis conserve le montant et les métadonnées renvoyés par son
moteur primes/ARR.

Configurer les deux variables suivantes avec le même secret interne que dans
Bonus Tracker :

```text
BONUS_TRACKER_UPSELL_ESTIMATOR_URL=https://<bonus-tracker>/api/internal/upsell-arr-estimate
BONUS_TRACKER_INTERNAL_TOKEN=<secret partagé>
```

Après la migration et la configuration, recalculer les lignes existantes avec
`bin/rails upsell_arr:refresh`. Une ligne non rattachée ou non valorisable est
affichée comme indisponible ; aucune moyenne fixe de secours n'est appliquée.

## Attribution portefeuille depuis la BI

La rubrique « Attribution portefeuille » prépare la campagne suivante à partir
de la BI (onglet par défaut). L'onglet « données brutes » conserve la campagne
en cours telle que saisie dans l'outil, jusqu'à sa clôture dans l'Historique.

- Un compte est un company set, ou un user pro rattaché à aucun set. Son AM est
  le responsable AM du company set s'il existe, sinon celui du user pro. Il est
  rapproché d'un utilisateur de l'outil par son e-mail ; un AM inconnu de
  l'outil apparaît en « Hors outil ».
- L'ARR est la commission SideCare (primes HT × taux de commission total) des
  contrats internes santé et prévoyance actifs. Le trimestre de référence est le
  T3 de l'année précédente de janvier à mars, son T4 en avril et mai, le T1 de
  l'année en cours de juin à décembre. Un contrat signé avant le 1er juin de
  l'année de ce trimestre vaut sa facturation du trimestre, annualisée, si les
  trois mois sont facturés sans anomalie. Tout autre contrat suit le moteur ARR
  d'Analytics (`AnalyticsArr`, `BiArrEstimateSql`), inchangé, qui lit les
  factures de cette même année. Un contrat en vigueur sans salarié visible n'est
  pas valorisé quand un contrat du même risque du compte vaut le trimestre de
  référence : ses salariés y sont facturés (groupe facturé sur sa tête).
- « Comptes sans AM » liste les comptes sans AM de plus de 2 000 € d'ARR ; sous
  5 000 €, seulement ceux qui ont au moins un produit santé standard
  (`offer_kind` différent de 3, « sur mesure »).

La requête est dans `app/services/bi_portfolio_query.sql`. `BiPortfolioSyncJob`
la rejoue chaque jour à 11h et 17h (heure de Paris, `config/recurring.yml`,
exécuté par le process `worker`) et remplace la table `bi_accounts`. Un admin
peut aussi lancer « Synchroniser maintenant » depuis la page.

Variables Scalingo :

```text
BI_BIGQUERY_CREDENTIALS_JSON=<clé JSON du compte de service>
BI_BIGQUERY_PROJECT_ID=dogwood-method-256009   # défaut
BI_BIGQUERY_DATASET=BI_EU                      # défaut
BI_BIGQUERY_LOCATION=EU                        # défaut
```

Le compte de service n'a besoin que des rôles « BigQuery Data Viewer » sur le
dataset `BI_EU` et « BigQuery Job User » sur le projet.

Le compte dédié à cette application est
`pilotage-am-bi@dogwood-method-256009.iam.gserviceaccount.com`. Sa clé est
conservée dans `BI_BIGQUERY_CREDENTIALS_JSON` sur Scalingo, jamais dans Git.
La configuration Google Sheets utilise ses propres variables et reste indépendante.

### Déploiement et vérification

L'application Scalingo `ai-pilotage-am` se déploie par son dépôt Git direct ;
aucun lien GitHub automatique n'est configuré. Après validation et fusion :

```sh
git pull --ff-only origin main
git push scalingo main
scalingo --app ai-pilotage-am scale worker:1
scalingo --app ai-pilotage-am ps
```

Le hook `postdeploy` du `Procfile` applique les migrations avec
`bin/rails db:prepare` avant que Scalingo ne bascule le trafic vers la nouvelle
version. Un échec de migration fait échouer le déploiement. Vérifier
que `web` et `worker` sont tous deux démarrés, puis ouvrir « Attribution
portefeuille » et lancer « Synchroniser maintenant ». Le message de succès
doit indiquer le nombre de comptes importés et la page afficher la date de
dernière synchronisation. Le worker exécute ensuite les tâches de 11 h et
17 h, heure de Paris.
