# "Gestion des droits": the ceiling of accounts per person, by role, on the AM and CSM sides (AccountLimit). Only the
# ceilings admins changed from their default are kept, as { "am" => { role key => n }, "csm" => { ... } }.
class AddAccountLimitsToAppSettings < ActiveRecord::Migration[8.1]
  def change
    add_column :app_settings, :account_limits, :jsonb, default: {}, null: false
  end
end
