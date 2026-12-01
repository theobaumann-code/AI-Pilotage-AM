# "Attribution portefeuille" follows each account's CSM as well as its AM. The BO's CSM of every account, synced like
# its AM, and a "suivi" ("am" or "csm") on every projection record, so that the CSM projection's departures, recruits,
# teams and moves are kept apart from the AM one - an account can be moved to another CSM without touching its AM.
class AddCsmToPortfolioAttribution < ActiveRecord::Migration[8.1]
  def change
    add_column :bi_accounts, :csm_email, :string
    add_column :bi_accounts, :csm_name, :string
    add_index :bi_accounts, :csm_email

    %i[projection_moves projection_departures projection_recruits projection_teams].each do |table|
      add_column table, :suivi, :string, default: "am", null: false
    end

    remove_index :projection_moves, [ :kind, :bi_id ], unique: true
    add_index :projection_moves, [ :suivi, :kind, :bi_id ], unique: true
    remove_index :projection_departures, :user_id, unique: true
    add_index :projection_departures, [ :suivi, :user_id ], unique: true
    add_index :projection_departures, :user_id
    remove_index :projection_teams, "lower((name)::text)", name: "index_projection_teams_on_lower_name", unique: true
    add_index :projection_teams, "suivi, lower((name)::text)", name: "index_projection_teams_on_suivi_and_lower_name", unique: true
  end
end
