class CreateNewContractOnboardings < ActiveRecord::Migration[8.1]
  def change
    # "Suivi des résiliations": where a produit renewed as a "Nouveau contrat" stands in its set-up (sales file,
    # signature, onboarding). A produit with no row is still at the first step.
    create_table :new_contract_onboardings do |t|
      t.references :deal, null: false, foreign_key: { on_delete: :cascade }, index: { unique: true }
      t.references :user, foreign_key: { on_delete: :nullify }
      t.string :step, null: false
      t.timestamps
    end
  end
end
