# "Démarches de renouvellement": a produit set aside by hand is either excluded from the follow-up, or forced as
# signed and sent to the insurer (its letter went through outside what the BO shows).
class AddKindToTerminationExclusions < ActiveRecord::Migration[8.1]
  def change
    add_column :termination_exclusions, :kind, :string, default: "excluded", null: false
  end
end
