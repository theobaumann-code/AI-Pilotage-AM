Rails.application.routes.draw do
  get "api/internal/renewal-uplifts", to: "internal/renewal_uplifts#index"
  get "api/internal/cross-sell", to: "internal/renewal_uplifts#cross_sell"
  get "api/internal/am-leaderboard", to: "internal/am_leaderboard#index"
  devise_for :users, controllers: { omniauth_callbacks: "users/omniauth_callbacks" }
  devise_scope :user do
    get "users/sign_in", to: "devise/sessions#new", as: :new_user_session
    delete "users/sign_out", to: "devise/sessions#destroy", as: :destroy_user_session
  end
  # A fresh CSRF token for a page left open while the session was renewed in another tab (lib/csrf_fetch.js).
  get "csrf-token", to: "csrf_tokens#show", as: :csrf_token

  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check

  # Render dynamic PWA files from app/views/pwa/* (remember to link manifest in application.html.erb)
  # get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  # get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker

  resource :portfolio, only: [ :show ], controller: "portfolio" do
    get :export_produits
  end
  resource :pilotage, only: [ :show ], controller: "pilotage" do
    get :export_upsells
    get :export_produits
    get :export_risque
    get :export_churn
  end
  resource :gestion_droits, only: [ :show ], controller: "gestion_droits" do
    patch :account_limits
  end
  resource :attribution_portefeuille, only: [ :show ], controller: "attribution_portefeuille" do
    get :export
    post :sync_bi
    post :force_billed
    post :unforce_billed
  end
  # Temporary rubric, to be removed with BiPendingTermination.
  resource :resiliations_en_attente, only: [ :show ], path: "resiliations-en-attente", controller: "resiliations_en_attente" do
    post :sync
    post :refresh
    post :exclude
    post :reinstate
    post :onboarding_step
    post :onboarding_mail_date
    post :transition
  end
  # "Dashboard CSM" moved on 2026-11-19 to the CSM section of the KAM toolbox (ai-prezantichurn): its old URLs, and
  # their sub-pages, send bookmarks there.
  csm_dashboard_url = "https://ai-prezantichurn.osc-fr1.scalingo.io/dashboard-csm"
  get "dashboard-csm", to: redirect(csm_dashboard_url, status: 301)
  { "pilotage" => "pilotage", "productivite" => "productivite", "qualite" => "qualite",
    "experience-client" => "experience", "recap-client" => "clients" }.each do |old_path, new_path|
    get "dashboard-csm/#{old_path}", to: redirect("#{csm_dashboard_url}/#{new_path}", status: 301)
  end
  resource :sidecare_mcp_connection, only: [ :create, :destroy ] do
    get :callback
  end
  resource :projection_portefeuille, only: [ :show, :destroy ], controller: "projection_portefeuille" do
    post :bulk
    post :assign_holder
    get :export
    get :export_repartition
    post :toggle_departure
    post :recruits, action: :create_recruit
    patch "recruits/:recruit_id", action: :update_recruit, as: :update_recruit
    delete "recruits/:recruit_id", action: :destroy_recruit, as: :recruit
    post :teams, action: :create_team
    delete "teams/:team_id", action: :destroy_team, as: :team
  end
  resource :autres_statistiques, only: [ :show ], controller: "autres_statistiques"
  resource :arr_et_primes, only: [ :show ], path: "arr-et-primes", controller: "arr_et_primes" do
    get :export
    post :refresh
  end
  # "Attribution des onboarding", third tab: who can still take accounts.
  resource :capacite_onboarding, only: [ :show ], path: "suivi-onboarding/capacite", controller: "capacite_onboarding"
  # "Coordination du paramétrage": every onboarding handed to an AM, by appointment.
  resource :coordination_parametrage, only: [ :show ], path: "coordination-parametrage", controller: "coordination_parametrage"
  # "Attribution des onboarding", second tab: HubSpot's Sales PRO pipeline.
  resource :pipeline_sales_pro, only: [ :show ], path: "suivi-onboarding/pipeline-sales-pro", controller: "pipeline_sales_pro" do
    post :refresh
    post :assign
    post :exclude
    post :reinstate
  end
  # Then each deal handed to an AM, through its onboarding.
  resource :onboarding_en_cours, only: [ :show ], path: "onboarding-en-cours", controller: "onboarding_en_cours" do
    post :step
    post :check
    post :reassign
    post :csm, action: :assign_csm
    post :rdv, action: :schedule
    post :mail, action: :mail_date
    get :takt
    post :notes, action: :create_note
    delete :note, action: :destroy_note
    patch :settings
    patch :arr_tiers
    patch :arr_objective
    post :inbound, action: :create_inbound
    delete :inbound, action: :destroy_inbound
  end
  resources :companies, only: [ :create, :update, :destroy ] do
    member { patch :reassign_am }
  end
  resources :deals, only: [ :create, :update, :destroy ] do
    member { patch :reassign_am }
  end
  resources :users, only: [ :create, :update, :destroy ]
  resource :historique, only: [ :show ], controller: "historique"
  resources :archive_entries, only: [ :update ]
  resources :trash_batches, only: [ :create, :destroy ] do
    member { patch :restore }
  end
  resource :year_closure, only: [ :create ], controller: "year_closures"
  resource :app_setting, only: [ :update ], controller: "app_settings"
  resources :non_accompagne_churn_entries, only: [ :create, :update, :destroy ]
  resources :risk_notes, only: [ :create, :destroy ]
  resources :other_impacts, only: [ :create, :update, :destroy ]
  get "import" => "imports#new", as: :new_import
  get "import/template/:type" => "imports#template", as: :import_template, constraints: { type: /produit|upsell/ }
  post "import/preview" => "imports#preview", as: :preview_import
  post "import" => "imports#create", as: :import

  # Defines the root path route ("/")
  root "portfolio#show"
end
