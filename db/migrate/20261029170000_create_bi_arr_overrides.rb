# "Attribution portefeuille": an account whose ARR an admin forced to its real invoicing instead of the Analytics
# estimate (a legitimate, exceptional gap). Keyed on the BI account, so the full replace of bi_accounts keeps it.
# bi_accounts keeps both readings of its ARR, so that forcing or undoing it needs no new BI sync.
class CreateBiArrOverrides < ActiveRecord::Migration[8.1]
  def change
    create_table :bi_arr_overrides do |t|
      t.string :kind, null: false
      t.bigint :bi_id, null: false
      t.references :user, foreign_key: { on_delete: :nullify }
      t.string :reason
      t.timestamps
    end
    add_index :bi_arr_overrides, [ :kind, :bi_id ], unique: true

    add_column :bi_accounts, :arr_variants, :jsonb
    add_column :bi_accounts, :arr_forced, :boolean, default: false, null: false
  end
end
