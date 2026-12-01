# Accounts signed but still onboarding (BiPortfolioSync): how many of their contracts are, and the BO user pros each
# account is made of, to tie the "Onboarding en cours" cards to the accounts they already are in the projection.
class AddOnboardingToBiAccounts < ActiveRecord::Migration[8.1]
  def change
    add_column :bi_accounts, :onboarding_contracts_count, :integer, default: 0, null: false
    add_column :bi_accounts, :user_pro_ids, :bigint, array: true, default: [], null: false
  end
end
