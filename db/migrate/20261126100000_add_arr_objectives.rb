# "Onboarding en cours": the ARR expected of each AM / KAM. The default amount of each tier (ArrTier), changed by
# admins, and per person a tier other than their role's and / or an amount of their own.
class AddArrObjectives < ActiveRecord::Migration[8.1]
  def change
    add_column :app_settings, :arr_tiers, :jsonb, default: {}, null: false
    add_column :users, :arr_tier, :string
    add_column :users, :expected_arr, :decimal, precision: 12, scale: 0
  end
end
