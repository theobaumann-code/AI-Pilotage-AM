class CreateTerminationExclusions < ActiveRecord::Migration[8.1]
  def change
    # Temporary "Suivi des résiliations" rubric: a produit an AM set aside by hand (its letter sits on another BO
    # company, say), kept out of the letter counts. Dropped with bi_pending_terminations.
    create_table :termination_exclusions do |t|
      t.references :deal, null: false, foreign_key: { on_delete: :cascade }, index: { unique: true }
      t.references :user, foreign_key: { on_delete: :nullify }
      t.string :reason
      t.timestamps
    end
  end
end
