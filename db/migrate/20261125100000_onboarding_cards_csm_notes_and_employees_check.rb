# "Onboarding en cours": each card gets a CSM besides its AM, a log of comments, and its "Attribution Zendesk" check
# becomes "Intégration salariés". The cards already onboarded keep every check ticked (a done card must), so the new
# one starts ticked for them.
class OnboardingCardsCsmNotesAndEmployeesCheck < ActiveRecord::Migration[8.1]
  def up
    add_reference :hubspot_deal_assignments, :csm, foreign_key: { to_table: :users, on_delete: :nullify }
    add_column :hubspot_deal_assignments, :check_employees, :boolean, default: false, null: false
    execute "UPDATE hubspot_deal_assignments SET check_employees = TRUE WHERE onboarding_step = 'Onboarding fait'"
    remove_column :hubspot_deal_assignments, :check_zendesk

    create_table :onboarding_notes do |t|
      t.references :hubspot_deal_assignment, null: false, foreign_key: { on_delete: :cascade }
      # A comment outlives its author, should they be deleted.
      t.references :user, foreign_key: { on_delete: :nullify }
      t.text :content, null: false
      t.timestamps
    end
  end

  def down
    drop_table :onboarding_notes
    add_column :hubspot_deal_assignments, :check_zendesk, :boolean, default: false, null: false
    execute "UPDATE hubspot_deal_assignments SET check_zendesk = check_employees"
    remove_column :hubspot_deal_assignments, :check_employees
    remove_reference :hubspot_deal_assignments, :csm, foreign_key: { to_table: :users }
  end
end
