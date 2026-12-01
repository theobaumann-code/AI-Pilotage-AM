class MoveNewContractOnboardingsToCompanies < ActiveRecord::Migration[8.1]
  # The steps as they stood when the Kanban moved to one card per company, from the first to the last.
  STEPS = [ "Fichier Sales à créer", "Fichier Sales créé", "Signature en attente", "Nouveau contrat signé", "Contrat onboardé" ].freeze

  # "Démarches de renouvellement": the new contracts' set-up is followed per company, no longer per produit. A company
  # whose produits stood at different steps keeps the most advanced one (the latest moved on a tie).
  def up
    add_reference :new_contract_onboardings, :company, foreign_key: { on_delete: :cascade }, index: false

    execute <<~SQL
      UPDATE new_contract_onboardings o SET company_id = d.company_id FROM deals d WHERE d.id = o.deal_id
    SQL
    steps = "ARRAY[#{STEPS.map { |s| connection.quote(s) }.join(", ")}]::varchar[]"
    execute <<~SQL
      DELETE FROM new_contract_onboardings o USING new_contract_onboardings k
      WHERE o.company_id = k.company_id AND o.id <> k.id
        AND (array_position(#{steps}, o.step), o.updated_at, o.id) < (array_position(#{steps}, k.step), k.updated_at, k.id)
    SQL

    change_column_null :new_contract_onboardings, :company_id, false
    add_index :new_contract_onboardings, :company_id, unique: true
    remove_reference :new_contract_onboardings, :deal, foreign_key: { on_delete: :cascade }, index: { unique: true }
  end

  def down
    raise ActiveRecord::IrreversibleMigration, "les étapes par produit ont été fusionnées par entreprise"
  end
end
