# "Démarches de renouvellement": an AM who left the team hands their cards to a transition AM, who follows and moves
# them without the companies changing owner - their NRR stays with the original AM (Company#user).
class AddTransitionUserToUsers < ActiveRecord::Migration[8.1]
  def change
    add_reference :users, :transition_user, foreign_key: { to_table: :users, on_delete: :nullify }
  end
end
