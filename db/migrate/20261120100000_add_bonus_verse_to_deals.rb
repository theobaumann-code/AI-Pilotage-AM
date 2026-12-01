# Suivi des upsells : case « Bonus versé » sur chaque upsell, pour savoir si le bonus CSM lié à la signature a été
# payé. Un upsell « Signé Sales » ne donne lieu à aucun bonus CSM (voir UpsellDeal#bonus_csm_du?).
class AddBonusVerseToDeals < ActiveRecord::Migration[8.1]
  def change
    add_column :deals, :bonus_verse, :boolean, null: false, default: false
  end
end
