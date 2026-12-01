# "Démarches de renouvellement": the day the renewal mail was sent to the client, shown on the company's card in place
# of its step select, and as the card's date in "Coordination du paramétrage" (a renew's "Date rdv").
class AddMailSentOnToNewContractOnboardings < ActiveRecord::Migration[8.1]
  def change
    add_column :new_contract_onboardings, :mail_sent_on, :date
  end
end
