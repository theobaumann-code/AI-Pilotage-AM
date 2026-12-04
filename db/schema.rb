# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_04_100000) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "app_settings", force: :cascade do |t|
    t.jsonb "account_limits", default: {}, null: false
    t.integer "annee_en_cours", default: 2026, null: false
    t.decimal "arr_non_accompagne", default: "0.0", null: false
    t.jsonb "arr_tiers", default: {}, null: false
    t.decimal "churn_projete_non_accompagne", default: "0.0", null: false
    t.datetime "created_at", null: false
    t.date "onboarding_deadline", default: "2026-12-31", null: false
    t.integer "onboarding_delay_days", default: 10, null: false
    t.integer "onboarding_go_conversion_rate", default: 95, null: false
    t.integer "onboarding_mail_lag_days", default: 0, null: false
    t.decimal "onboarding_pending_conversion_rate", precision: 4, scale: 1, default: "48.6", null: false
    t.integer "onboarding_rdv_lag_days", default: 0, null: false
    t.date "onboarding_signed_since", default: "2026-11-01", null: false
    t.date "pending_terminations_imported_through"
    t.datetime "pending_terminations_synced_at"
    t.decimal "taux_renouvellement_non_accompagne", default: "0.0", null: false
    t.datetime "updated_at", null: false
  end

  create_table "archive_entries", force: :cascade do |t|
    t.string "am_name", null: false
    t.decimal "arr", precision: 12, scale: 2, default: "0.0", null: false
    t.string "assureur"
    t.string "college"
    t.string "company_name", null: false
    t.datetime "created_at", null: false
    t.string "deal_type", null: false
    t.string "identifiant"
    t.integer "nombre_salaries", default: 0, null: false
    t.integer "probabilite_signature", default: 0, null: false
    t.string "produit", null: false
    t.string "statut_renouvellement"
    t.string "statut_signature"
    t.decimal "taux", precision: 6, scale: 2, default: "0.0", null: false
    t.bigint "trash_batch_id"
    t.datetime "updated_at", null: false
    t.decimal "upsell_amount", precision: 12, scale: 2, default: "0.0", null: false
    t.bigint "user_id"
    t.integer "year", null: false
    t.index ["trash_batch_id"], name: "index_archive_entries_on_trash_batch_id"
    t.index ["user_id"], name: "index_archive_entries_on_user_id"
    t.index ["year"], name: "index_archive_entries_on_year"
  end

  create_table "bi_accounts", force: :cascade do |t|
    t.string "am_email"
    t.string "am_name"
    t.decimal "arr", precision: 12, scale: 2, default: "0.0", null: false
    t.decimal "arr_billed", precision: 12, scale: 2, default: "0.0", null: false
    t.jsonb "arr_calculation"
    t.decimal "arr_estimated", precision: 12, scale: 2, default: "0.0", null: false
    t.boolean "arr_forced", default: false, null: false
    t.decimal "arr_prevoyance", precision: 12, scale: 2, default: "0.0", null: false
    t.decimal "arr_sante", precision: 12, scale: 2, default: "0.0", null: false
    t.string "arr_source"
    t.jsonb "arr_variants"
    t.bigint "bi_id", null: false
    t.integer "contracts_count", default: 0, null: false
    t.integer "contracts_estimated", default: 0, null: false
    t.datetime "created_at", null: false
    t.string "csm_email"
    t.string "csm_name"
    t.integer "employees_count"
    t.boolean "has_prevoyance", default: false, null: false
    t.boolean "has_sante", default: false, null: false
    t.boolean "has_standard_sante", default: false, null: false
    t.boolean "has_sur_mesure_sante", default: false, null: false
    t.string "kind", null: false
    t.string "name"
    t.integer "onboarding_contracts_count", default: 0, null: false
    t.string "siren"
    t.datetime "synced_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_pro_ids", default: [], null: false, array: true
    t.integer "user_pros_count", default: 0, null: false
    t.index ["am_email"], name: "index_bi_accounts_on_am_email"
    t.index ["csm_email"], name: "index_bi_accounts_on_csm_email"
    t.index ["kind", "bi_id"], name: "index_bi_accounts_on_kind_and_bi_id", unique: true
  end

  create_table "bi_arr_overrides", force: :cascade do |t|
    t.bigint "bi_id", null: false
    t.datetime "created_at", null: false
    t.string "kind", null: false
    t.string "reason"
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.index ["kind", "bi_id"], name: "index_bi_arr_overrides_on_kind_and_bi_id", unique: true
    t.index ["user_id"], name: "index_bi_arr_overrides_on_user_id"
  end

  create_table "bi_pending_terminations", force: :cascade do |t|
    t.bigint "account_bi_id", null: false
    t.string "account_kind", null: false
    t.bigint "bi_id", null: false
    t.integer "college_type"
    t.decimal "contract_arr", precision: 12, scale: 2
    t.date "created_on"
    t.string "name"
    t.integer "operation_status"
    t.integer "product_type"
    t.string "social_name"
    t.datetime "synced_at", null: false
    t.bigint "terminable_id"
    t.string "terminable_type"
    t.date "termination_date"
    t.bigint "user_pro_id"
    t.index ["account_kind", "account_bi_id"], name: "idx_on_account_kind_account_bi_id_02d11a3fb4"
    t.index ["bi_id"], name: "index_bi_pending_terminations_on_bi_id", unique: true
  end

  create_table "companies", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.bigint "referent_id"
    t.boolean "risque_manque_offres", default: false, null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index "lower((name)::text)", name: "index_companies_on_lower_name", unique: true
    t.index ["referent_id"], name: "index_companies_on_referent_id"
    t.index ["user_id"], name: "index_companies_on_user_id"
  end

  create_table "deals", force: :cascade do |t|
    t.boolean "a_resilier", default: false, null: false
    t.decimal "arr", precision: 12, scale: 2, default: "0.0", null: false
    t.datetime "arr_estimated_at"
    t.string "arr_estimation_formula_version"
    t.text "arr_estimation_reference"
    t.string "arr_estimation_source"
    t.string "assureur"
    t.boolean "bonus_verse", default: false, null: false
    t.text "churn_comment"
    t.string "churn_reason"
    t.string "college"
    t.bigint "company_id", null: false
    t.datetime "created_at", null: false
    t.string "identifiant"
    t.integer "nombre_salaries", default: 0, null: false
    t.integer "probabilite_signature", default: 0, null: false
    t.string "produit", null: false
    t.integer "risque_churn", default: 0, null: false
    t.string "statut_renouvellement"
    t.string "statut_signature"
    t.decimal "taux", precision: 6, scale: 2, default: "0.0", null: false
    t.string "type", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.index ["company_id", "produit", "college", "assureur"], name: "index_deals_on_company_produit_college_assureur", unique: true, where: "((type)::text = 'ProduitDeal'::text)"
    t.index ["company_id"], name: "index_deals_on_company_id"
    t.index ["produit", "identifiant"], name: "index_deals_on_produit_and_identifiant_active", unique: true, where: "(((type)::text = 'ProduitDeal'::text) AND (identifiant IS NOT NULL))"
    t.index ["user_id"], name: "index_deals_on_user_id"
  end

  create_table "hubspot_deal_assignments", force: :cascade do |t|
    t.decimal "arr", precision: 12, scale: 2
    t.bigint "assigned_by_id"
    t.boolean "check_bo", default: false, null: false
    t.boolean "check_emails", default: false, null: false
    t.boolean "check_employees", default: false, null: false
    t.boolean "check_setup", default: false, null: false
    t.datetime "created_at", null: false
    t.bigint "csm_id"
    t.string "deal_name"
    t.date "date_rdv"
    t.boolean "date_rdv_from_calendar", default: false, null: false
    t.string "deal_url"
    t.string "hubspot_deal_id"
    t.datetime "onboarding_at"
    t.bigint "onboarding_by_id"
    t.string "onboarding_step", default: "Onboarding à faire", null: false
    t.string "sales_name"
    t.string "source", default: "hubspot", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.date "mail_sent_on"
    t.index ["assigned_by_id"], name: "index_hubspot_deal_assignments_on_assigned_by_id"
    t.index ["csm_id"], name: "index_hubspot_deal_assignments_on_csm_id"
    t.index ["hubspot_deal_id"], name: "index_hubspot_deal_assignments_on_hubspot_deal_id", unique: true
    t.index ["onboarding_by_id"], name: "index_hubspot_deal_assignments_on_onboarding_by_id"
    t.index ["user_id"], name: "index_hubspot_deal_assignments_on_user_id"
  end

  create_table "hubspot_deal_exclusions", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "deal_name"
    t.bigint "excluded_by_id"
    t.string "hubspot_deal_id", null: false
    t.boolean "reinstated", default: false, null: false
    t.datetime "updated_at", null: false
    t.index ["excluded_by_id"], name: "index_hubspot_deal_exclusions_on_excluded_by_id"
    t.index ["hubspot_deal_id"], name: "index_hubspot_deal_exclusions_on_hubspot_deal_id", unique: true
  end

  create_table "new_contract_onboardings", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.date "mail_sent_on"
    t.string "step", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.bigint "company_id", null: false
    t.index ["company_id"], name: "index_new_contract_onboardings_on_company_id", unique: true
    t.index ["user_id"], name: "index_new_contract_onboardings_on_user_id"
  end

  create_table "non_accompagne_churn_entries", force: :cascade do |t|
    t.decimal "amount", precision: 12, scale: 2, default: "0.0", null: false
    t.string "company_name", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  create_table "onboarding_notes", force: :cascade do |t|
    t.text "content", null: false
    t.datetime "created_at", null: false
    t.bigint "hubspot_deal_assignment_id", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.index ["hubspot_deal_assignment_id"], name: "index_onboarding_notes_on_hubspot_deal_assignment_id"
    t.index ["user_id"], name: "index_onboarding_notes_on_user_id"
  end

  create_table "other_impacts", force: :cascade do |t|
    t.decimal "amount", precision: 12, scale: 2, default: "0.0", null: false
    t.integer "annee", null: false
    t.text "comment"
    t.bigint "company_id", null: false
    t.datetime "created_at", null: false
    t.string "produit", default: "Mutuelle", null: false
    t.string "statut", default: "En cours", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id"], name: "index_other_impacts_on_company_id"
  end

  create_table "projection_departures", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "suivi", default: "am", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["suivi", "user_id"], name: "index_projection_departures_on_suivi_and_user_id", unique: true
    t.index ["user_id"], name: "index_projection_departures_on_user_id"
  end

  create_table "projection_moves", force: :cascade do |t|
    t.string "action", null: false
    t.bigint "bi_id", null: false
    t.datetime "created_at", null: false
    t.bigint "created_by_id"
    t.string "kind", null: false
    t.string "original_am_email"
    t.bigint "recruit_id"
    t.string "suivi", default: "am", null: false
    t.bigint "team_id"
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.index ["created_by_id"], name: "index_projection_moves_on_created_by_id"
    t.index ["recruit_id"], name: "index_projection_moves_on_recruit_id"
    t.index ["suivi", "kind", "bi_id"], name: "index_projection_moves_on_suivi_and_kind_and_bi_id", unique: true
    t.index ["team_id"], name: "index_projection_moves_on_team_id"
    t.index ["user_id"], name: "index_projection_moves_on_user_id"
  end

  create_table "projection_recruits", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.string "role", null: false
    t.string "suivi", default: "am", null: false
    t.datetime "updated_at", null: false
  end

  create_table "projection_teams", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.string "suivi", default: "am", null: false
    t.datetime "updated_at", null: false
    t.index "suivi, lower((name)::text)", name: "index_projection_teams_on_suivi_and_lower_name", unique: true
  end

  create_table "risk_notes", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.text "content", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["company_id"], name: "index_risk_notes_on_company_id"
    t.index ["user_id"], name: "index_risk_notes_on_user_id"
  end

  create_table "sidecare_mcp_connections", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.text "credential_ciphertext", null: false
    t.string "name", default: "sidecare", null: false
    t.datetime "updated_at", null: false
    t.index ["name"], name: "index_sidecare_mcp_connections_on_name", unique: true
  end

  create_table "termination_exclusions", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "deal_id", null: false
    t.string "kind", default: "excluded", null: false
    t.string "reason"
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.index ["deal_id"], name: "index_termination_exclusions_on_deal_id", unique: true
    t.index ["user_id"], name: "index_termination_exclusions_on_user_id"
  end

  create_table "trash_batches", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "deleted_at", null: false
    t.bigint "deleted_by_id"
    t.datetime "updated_at", null: false
    t.integer "year", null: false
    t.index ["deleted_by_id"], name: "index_trash_batches_on_deleted_by_id"
  end

  create_table "users", force: :cascade do |t|
    t.boolean "active", default: true, null: false
    t.boolean "admin", default: false, null: false
    t.string "arr_tier"
    t.datetime "created_at", null: false
    t.string "email", default: "", null: false
    t.decimal "expected_arr", precision: 12
    t.string "encrypted_password", default: "", null: false
    t.string "name", null: false
    t.string "poste"
    t.boolean "reader", default: false, null: false
    t.datetime "remember_created_at"
    t.datetime "reset_password_sent_at"
    t.string "reset_password_token"
    t.bigint "transition_user_id"
    t.datetime "updated_at", null: false
    t.index ["email"], name: "index_users_on_email", unique: true
    t.index ["reset_password_token"], name: "index_users_on_reset_password_token", unique: true
    t.index ["transition_user_id"], name: "index_users_on_transition_user_id"
  end

  add_foreign_key "archive_entries", "trash_batches"
  add_foreign_key "archive_entries", "users"
  add_foreign_key "bi_arr_overrides", "users", on_delete: :nullify
  add_foreign_key "companies", "users"
  add_foreign_key "companies", "users", column: "referent_id", on_delete: :nullify
  add_foreign_key "deals", "companies"
  add_foreign_key "deals", "users"
  add_foreign_key "hubspot_deal_assignments", "users"
  add_foreign_key "hubspot_deal_assignments", "users", column: "assigned_by_id", on_delete: :nullify
  add_foreign_key "hubspot_deal_assignments", "users", column: "csm_id", on_delete: :nullify
  add_foreign_key "hubspot_deal_assignments", "users", column: "onboarding_by_id", on_delete: :nullify
  add_foreign_key "hubspot_deal_exclusions", "users", column: "excluded_by_id", on_delete: :nullify
  add_foreign_key "new_contract_onboardings", "companies", on_delete: :cascade
  add_foreign_key "new_contract_onboardings", "users", on_delete: :nullify
  add_foreign_key "onboarding_notes", "hubspot_deal_assignments", on_delete: :cascade
  add_foreign_key "onboarding_notes", "users", on_delete: :nullify
  add_foreign_key "other_impacts", "companies"
  add_foreign_key "projection_departures", "users", on_delete: :cascade
  add_foreign_key "projection_moves", "projection_recruits", column: "recruit_id", on_delete: :cascade
  add_foreign_key "projection_moves", "projection_teams", column: "team_id", on_delete: :cascade
  add_foreign_key "projection_moves", "users", column: "created_by_id", on_delete: :nullify
  add_foreign_key "projection_moves", "users", on_delete: :cascade
  add_foreign_key "risk_notes", "companies"
  add_foreign_key "risk_notes", "users"
  add_foreign_key "termination_exclusions", "deals", on_delete: :cascade
  add_foreign_key "termination_exclusions", "users", on_delete: :nullify
  add_foreign_key "trash_batches", "users", column: "deleted_by_id"
  add_foreign_key "users", "users", column: "transition_user_id", on_delete: :nullify
end
