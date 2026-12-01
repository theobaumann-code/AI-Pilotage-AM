# "Dashboard CSM" moved to the KAM toolbox (ai-prezantichurn), which reads its Zendesk tickets from BigQuery itself:
# the imported copy is no longer read here. The down direction recreates the table empty, as
# 20261117100000_create_csm_ticket_events.rb did.
class DropCsmTicketEvents < ActiveRecord::Migration[8.1]
  def up
    drop_table :csm_ticket_events
  end

  def down
    create_table :csm_ticket_events do |t|
      t.string :evenement, null: false
      t.date :jour, null: false
      t.bigint :ticket_id, null: false
      t.string :status
      t.string :equipe, null: false
      t.string :agent, null: false
      t.string :organisation
      t.string :cause_racine
      t.boolean :client_interne, null: false, default: false
      t.boolean :entrant, null: false, default: false
      t.boolean :sortant, null: false, default: false
      t.boolean :en_stock, null: false, default: false
      t.boolean :avis_positif, null: false, default: false
      t.boolean :avis_negatif, null: false, default: false
      t.boolean :avec_metriques, null: false, default: false
      t.boolean :reouvert, null: false, default: false
      t.integer :nb_reponses, null: false, default: 0
      t.boolean :transfert_equipe, null: false, default: false
      t.boolean :fcr, null: false, default: false
      t.float :resolution_ouvre_h
      t.float :premiere_reponse_ouvre_h
      t.date :date_creation_stock
      t.integer :j_sans_maj_stock
      t.integer :age_ouvres_stock
      t.datetime :synced_at, null: false
    end
    add_index :csm_ticket_events, [ :evenement, :ticket_id ], unique: true
    add_index :csm_ticket_events, :jour
  end
end
