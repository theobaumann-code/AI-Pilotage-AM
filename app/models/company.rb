class Company < ApplicationRecord
  belongs_to :user
  # The manager (admin/KAM) following this company's at-risk deals — set from Vue globale's "Entreprises à
  # risque" to spread that follow-up across managers. Independent of the AM (user), who owns the portfolio.
  belongs_to :referent, class_name: "User", optional: true

  normalizes :name, with: ->(name) { name.to_s.strip }

  # Archived years (Historique) keep the company's name as plain text, not a reference — carry a rename
  # over so a client's history doesn't split into two names.
  after_update_commit :rename_archive_entries, if: :saved_change_to_name?

  validate :referent_must_be_manager, if: :referent_id_changed?
  validate :owner_must_not_be_reader, if: :user_id_changed?

  has_many :deals, dependent: :destroy
  has_many :produit_deals, -> { where(type: "ProduitDeal") }, class_name: "ProduitDeal", inverse_of: :company
  has_many :upsell_deals, -> { where(type: "UpsellDeal") }, class_name: "UpsellDeal", inverse_of: :company
  has_many :risk_notes, dependent: :destroy
  has_many :other_impacts, dependent: :destroy
  # Only this year's impacts feed the KPIs and the "Autres impacts" table (see OtherImpact).
  has_many :current_other_impacts, -> { where(annee: AppSetting.instance.annee_en_cours) },
    class_name: "OtherImpact", inverse_of: :company

  validates :name, presence: true, uniqueness: { case_sensitive: false }

  # The Google Sheet export denormalizes company name and AM name onto each produit row — a rename or
  # reassignment doesn't touch any ProduitDeal itself, so it needs its own trigger to keep the sheet current.
  after_commit :sync_to_google_sheets, if: -> { saved_change_to_name? || saved_change_to_user_id? }

  def sync_to_google_sheets
    GoogleSheetsSyncJob.enqueue
  end

  def rename_archive_entries
    ArchiveEntry.where(company_name: name_before_last_save).update_all(company_name: name)
  end

  def owner_must_not_be_reader
    errors.add(:user, "ne peut pas être un lecteur") if user&.read_only?
  end

  def referent_must_be_manager
    return if referent.nil? || (referent.active? && referent.manager?)
    errors.add(:referent, "doit être un admin ou un KAM actif")
  end

  # A plain find_or_create_by!(name: ...) looks up by an exact, case-sensitive match — given the model's
  # own uniqueness rule (and its "lower(name)" DB index) is case-insensitive, that mismatch meant a name
  # differing only by case from an existing company (e.g. a CSV row spelling it "CARON SERVICES" against
  # an existing "Caron Services") would miss the lookup, then fail to insert a "duplicate" instead of
  # attaching to the company that was actually already there.
  def self.find_or_create_by_name!(name, user:)
    name = name.to_s.strip
    find_by("lower(name) = ?", name.downcase) || create!(name: name, user: user)
  end

  # The only way a company's AM ever changes — Deal never carries its own AM field, so this single
  # assignment is what "one company = one AM" means structurally (see original's reassignClientAM,
  # which had to manually walk every deal; here there's nothing else to update).
  def reassign_am!(new_user)
    update!(user: new_user)
  end

  # ---------- "Évolution de l'ARR par client" row math (computeClientEvolution in the original) ----------
  # Ported 1:1: produit deals drive arr_initial/churned/renewal math, upsold comes only from SIGNED upsell
  # deals, and avg_increase_pct is ARR-weighted across produit deals only (upsells never contribute a taux).

  # Excludes "subi" churn (company liquidated or acquired) from both this and `churned_arr` — see
  # PortfolioSummary#arr_initial for why it must come out of the denominator too, not just the churn figure.
  def arr_initial
    produit_deals.reject(&:churn_subi?).sum { |d| d.arr.to_f }
  end

  def churned_arr
    produit_deals.select(&:churned?).reject(&:churn_subi?).sum { |d| d.arr.to_f }
  end

  def upsold_arr
    upsell_deals.select(&:signed?).sum(&:upsell_amount)
  end

  # The client's "Validé" Autres impacts for the current year (manual, signed ARR amounts) — shown in its own
  # column of "Évolution de l'ARR par client" and part of final_arr, like the KPI's actual figures.
  def other_impact_arr
    current_other_impacts.select(&:validated?).sum { |i| i.amount.to_f }
  end

  def final_arr
    produit_deals.sum(&:final_arr) + upsold_arr + other_impact_arr
  end

  def evolution_pct
    arr_initial > 0 ? (final_arr - arr_initial) / arr_initial * 100 : nil
  end

  def avg_increase_pct
    return nil if arr_initial <= 0

    weighted = produit_deals.sum { |d| d.taux.to_f * d.arr.to_f }
    weighted / arr_initial
  end
end
