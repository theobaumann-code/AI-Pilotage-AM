class AddSidecareMcpConnection < ActiveRecord::Migration[8.1]
  def change
    create_table :sidecare_mcp_connections do |t|
      t.string :name, null: false, default: "sidecare"
      t.text :credential_ciphertext, null: false
      t.timestamps
    end
    add_index :sidecare_mcp_connections, :name, unique: true
    add_column :app_settings, :pending_terminations_imported_through, :date
    add_column :app_settings, :pending_terminations_synced_at, :datetime
  end
end
