module Internal
  # Read-only figures per AM for the sales TV (ai-salesoutbound, "Les AM à l'honneur"): the same NRR projeté
  # (the TV's ranking) and actuel, churn actuel and projeté (the "Projeté" churn card: actual churn plus the
  # risk-weighted churn of active contracts, the TV's churn ranking) and signed upsells as the Vue globale summary cards filtered on one AM. Server-to-server only,
  # behind its own token; it never writes.
  class AmLeaderboardController < ActionController::API
    include ActionController::HttpAuthentication::Token::ControllerMethods
    before_action :authenticate_reader!

    def index
      year = AppSetting.first&.annee_en_cours
      return head :service_unavailable unless year

      ams = User.assignable.order(:name).map do |user|
        summary = PortfolioSummary.vue_globale(ams: [ user.name ])
        { name: user.name, team: user.team_label, arrInitial: summary.arr_initial.to_f.round(2),
          nrr: summary.nrr_actual.to_f.round(2), nrrProjected: summary.nrr.to_f.round(2), churned: summary.churned.to_f.round(2),
          churnRate: summary.churn_rate.to_f.round(2), churnProjected: summary.churn_total.to_f.round(2),
          churnProjectedRate: summary.churn_total_rate.to_f.round(2), upsellSigned: summary.upsold_actual.to_f.round(2) }
      end
      signed = UpsellDeal.includes(:user, company: :user).where(statut_signature: UpsellDeal::STATUTS_SIGNES).order(:id).map do |deal|
        { company: deal.company.name, am: deal.effective_user.name, product: deal.produit,
          employees: deal.nombre_salaries, amount: deal.upsell_amount.to_f.round(2) }
      end

      response.headers["Cache-Control"] = "no-store"
      render json: { schemaVersion: 1, campaignYear: year, fetchedAt: Time.current.iso8601, ams: ams, signedUpsells: signed }
    end

    private

    def authenticate_reader!
      expected = ENV["SALESOUTBOUND_AM_BOARD_TOKEN"].to_s
      authorized = expected.present? && authenticate_with_http_token { |token, _|
        ActiveSupport::SecurityUtils.secure_compare(token, expected)
      }
      head :unauthorized unless authorized
    end
  end
end
