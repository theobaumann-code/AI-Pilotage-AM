module Internal
  # Narrow server-to-server export. Session users cannot access it without the
  # dedicated read token; it cannot update deals. Cross-sell exposes totals, overall and per AM.
  class RenewalUpliftsController < ActionController::API
    include ActionController::HttpAuthentication::Token::ControllerMethods
    before_action :authenticate_reader!

    # Settled increases: "Augmentation particulière" is an increase on client-specific terms, counted like
    # "Augmenté" here (final_arr applies its taux), so Analytics confirms it too instead of dropping it.
    CONFIRMED_STATUSES = [ "Augmenté", "Augmentation particulière" ].freeze

    def index
      year = AppSetting.first&.annee_en_cours
      return head :service_unavailable unless year
      return render json: { error: "campaign_mismatch" }, status: :conflict unless params[:campaign_year].to_s == year.to_s

      include_in_progress = params[:include_in_progress] == "true"
      include_new_contracts = params[:include_new_contracts] == "true"
      include_churn = params[:include_churn] == "true"
      include_churn_risk = params[:include_churn_risk] == "true"
      include_active = params[:include_active] == "true"
      deals = ProduitDeal.includes(:company).order(:id).to_a
      at_risk = include_churn_risk ? deals.reject(&:churned?).select { |deal| deal.risque_churn.to_f.positive? } : []
      active = include_active ? deals.reject(&:churned?) : []
      unless include_in_progress
        deals = deals.select { |deal| [ *CONFIRMED_STATUSES, *("Nouveau contrat" if include_new_contracts),
          *(ProduitDeal::CHURNED_STATUSES if include_churn) ].include?(deal.statut_renouvellement) }
      end
      response.headers["Cache-Control"] = "no-store"
      data = {
        schemaVersion: 1, campaignYear: year, priceYear: year + 1,
        fetchedAt: Time.current.iso8601,
        rows: deals.select { |deal| CONFIRMED_STATUSES.include?(deal.statut_renouvellement) }.map { |deal| renewal_row(deal) }
      }
      # Products the AM has settled on a new contract: Analytics pairs them with the BO's not yet signed
      # new contracts to project insurer switches.
      if include_new_contracts
        data[:newContractRows] = deals.select { |deal| deal.statut_renouvellement == "Nouveau contrat" }.map { |deal| renewal_row(deal) }
      end
      # Lost products, "subi" or not: Analytics' NRR keeps subi departures (liquidation, takeover) apart, like the
      # Churn card here.
      if include_churn
        data[:churnRows] = deals.select(&:churned?).map { |deal| renewal_row(deal) }
      end
      # Products still there that the AM sees at risk: Analytics' NRR weighs their upcoming churn by this
      # probability, like the projected ARR here (risk_adjusted_final_arr).
      if include_churn_risk
        data[:churnRiskRows] = at_risk.map { |deal| renewal_row(deal).merge(churnRiskPercent: deal.risque_churn.to_f) }
      end
      # Every product the AM still follows, whatever its status, with its churn probability (0 included): until the
      # campaign's year end, Analytics' NRR takes the AM's view over a termination letter recorded in the BO.
      if include_active
        data[:activeRows] = active.map { |deal| renewal_row(deal).merge(churnRiskPercent: deal.risque_churn.to_f) }
      end
      # The "Suivi des résiliations" list (produits "A résilier" or "Nouveau contrat", upsells on their way): OSP tools'
      # "Suivi des deals" puts their clients in its anticipated flow until a termination letter shows in the BO.
      if params[:include_terminations] == "true"
        followed = ResiliationsEnAttenteController.followed_deals
        # Set aside by hand: excluded from the follow-up, or forced as already terminated (letter outside the BO).
        set_aside = TerminationExclusion.where(deal_id: followed.map(&:id)).pluck(:deal_id, :kind).to_h
        data[:terminationRows] = followed.map { |deal| termination_row(deal, set_aside[deal.id]) }
      end
      # Every onboarding card handed to an AM (HubSpot deal or Inbound), with its appointment date: OSP tools'
      # "Suivi des deals" ranks the signed contracts still to set up by it.
      if params[:include_onboardings] == "true"
        data[:onboardingRows] = HubspotDealAssignment.order(:id).map { |card| onboarding_row(card) }
        data[:renewOnboardingRows] = renew_onboarding_rows
      end
      if include_in_progress
        data[:inProgressRows] = deals.select { |deal| deal.statut_renouvellement == "En cours" }.map { |deal| renewal_row(deal) }
        # Same weights as the unfiltered product table. Other statuses are only
        # aggregate reference figures: they never become confirmed renewals.
        data[:weighting] = {
          annualArr: deals.sum { |deal| deal.arr.to_f },
          gain: deals.sum { |deal| deal.arr.to_f * deal.taux.to_f / 100 },
          byStatus: deals.group_by(&:statut_renouvellement).map { |status, group|
            { status: status, rows: group.size, annualArr: group.sum { |deal| deal.arr.to_f },
              gain: group.sum { |deal| deal.arr.to_f * deal.taux.to_f / 100 } }
          }
        }
      end
      render json: data
    end

    def cross_sell
      year = AppSetting.first&.annee_en_cours
      return head :service_unavailable unless year
      return render json: { error: "campaign_mismatch" }, status: :conflict unless params[:campaign_year].to_s == year.to_s

      summary = PortfolioSummary.new(Company.includes(:user, upsell_deals: :user))
      # Each upsell counts for the AM carrying it: the one it was reassigned to, else the company's owner -
      # like "Mon portefeuille". Analytics' NRR adds it to that AM's book when filtered on an AM or a team.
      by_am = summary.upsell_deals.group_by { |deal| (deal.user || deal.company.user)&.name.to_s }
        .map { |name, deals| { accountManager: name, projectedArr: deals.sum(&:projection).to_f,
          signedArr: deals.select(&:signed?).sum(&:upsell_amount).to_f,
          projectedByRisk: {
            health: deals.sum { |deal| deal.projection.to_f * health_share(deal.produit) },
            provident: deals.sum { |deal| deal.projection.to_f * (1 - health_share(deal.produit)) }
          } } }
        .reject { |row| row[:projectedArr].zero? && row[:signedArr].zero? }
        .sort_by { |row| row[:accountManager] }
      response.headers["Cache-Control"] = "no-store"
      render json: { schemaVersion: 1, campaignYear: year, fetchedAt: Time.current.iso8601,
        projectedArr: summary.upsold.to_f, signedArr: summary.upsold_actual.to_f, byAccountManager: by_am }
    end

    private

    # Part of an upsell's ARR that is health: a "Mutuelle/Prévoyance" upsell splits like its per-employee rates.
    def health_share(produit)
      total = UpsellDeal.rate_per_employee_for(produit)
      total.positive? ? UpsellDeal.rate_per_employee_for("Mutuelle") * (produit.to_s.include?("Mutuelle") ? 1 : 0) / total : 0.0
    end

    def renewal_row(deal)
      { id: deal.id.to_s, clientName: deal.company.name, product: deal.produit,
        college: deal.college, insurer: deal.assureur, externalId: deal.identifiant,
        status: deal.statut_renouvellement, ratePercent: deal.taux.to_f,
        updatedAt: deal.updated_at.iso8601 }
    end

    def termination_row(deal, set_aside)
      upsell = deal.is_a?(UpsellDeal)
      { id: deal.id.to_s, kind: upsell ? "upsell" : "produit", clientName: deal.company.name, product: deal.produit,
        college: upsell ? nil : deal.college, insurer: upsell ? nil : deal.assureur,
        externalId: upsell ? nil : deal.identifiant,
        status: upsell ? deal.statut_signature : deal.statut_renouvellement, aResilier: !upsell && deal.a_resilier,
        accountManager: deal.effective_user&.name, excluded: set_aside == TerminationExclusion::EXCLUDED,
        forcedSigned: set_aside == TerminationExclusion::FORCED_SIGNED, updatedAt: deal.updated_at.iso8601 }
    end

    def onboarding_row(card)
      { hubspotDealId: card.hubspot_deal_id, dealName: card.deal_name, source: card.source,
        dateRdv: card.date_rdv&.iso8601, onboardingStep: card.onboarding_step, onboardingAt: card.onboarding_at&.iso8601,
        assignedAt: card.created_at.iso8601 }
    end

    # One row per company with a "Nouveau contrat" (a card of Démarches de renouvellement): its step and the day its
    # mails were sent, which OSP tools' "Suivi des deals" uses to order renewals (an acquisition uses its appointment).
    def renew_onboarding_rows
      companies = Company.where(id: ProduitDeal.where(statut_renouvellement: "Nouveau contrat").select(:company_id)).order(:id)
      onboardings = NewContractOnboarding.where(company_id: companies.map(&:id)).index_by(&:company_id)
      companies.map do |company|
        o = onboardings[company.id]
        { clientName: company.name, step: o&.step || NewContractOnboarding::STEPS.first, mailSentOn: o&.mail_sent_on&.iso8601 }
      end
    end

    def authenticate_reader!
      expected = ENV["ANALYTICS_RENEWAL_UPLIFTS_TOKEN"].to_s
      authorized = expected.present? && authenticate_with_http_token { |token, _|
        ActiveSupport::SecurityUtils.secure_compare(token, expected)
      }
      head :unauthorized unless authorized
    end
  end
end
