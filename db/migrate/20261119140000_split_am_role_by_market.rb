# The single "AM" role becomes three: "AM Small Market", "AM Mid Market" and "AM Senior". Every AM, and every planned
# recruit, starts as "AM Small Market" - the same 54-account ceiling as before -, then is set in "Gestion des droits".
class SplitAmRoleByMarket < ActiveRecord::Migration[8.1]
  def up
    execute "UPDATE users SET poste = 'AM Small Market' WHERE poste = 'AM'"
    execute "UPDATE projection_recruits SET role = 'AM Small Market' WHERE role = 'AM'"
  end

  def down
    execute "UPDATE users SET poste = 'AM' WHERE poste IN ('AM Small Market', 'AM Mid Market', 'AM Senior')"
    execute "UPDATE projection_recruits SET role = 'AM' WHERE role IN ('AM Small Market', 'AM Mid Market', 'AM Senior')"
  end
end
