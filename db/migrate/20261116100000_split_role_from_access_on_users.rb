# The role a person holds in the organisation (AM, KAM, TL AM...) is no longer tied to what they may do in the app
# (Admin / Utilisateur / Lecteur). "poste" now carries the role on its own, `admin`/`reader` the access, and the `kam`
# flag - which used to mean both "is a KAM" and "has admin rights" - goes away.
#
# Nobody loses or gains rights on deploy: today's KAMs keep their admin-level access (they become KAM + Admin, and an
# admin can bring them down to Utilisateur), today's plain users become AMs, and admins / lecteurs without a poste stay
# without a role until someone gives them one.
class SplitRoleFromAccessOnUsers < ActiveRecord::Migration[8.1]
  def up
    execute "UPDATE users SET poste = 'KAM', admin = TRUE, reader = FALSE WHERE kam = TRUE AND poste IS NULL"
    execute "UPDATE users SET poste = 'AM' WHERE poste IS NULL AND admin = FALSE AND kam = FALSE AND reader = FALSE"
    remove_column :users, :kam
  end

  def down
    add_column :users, :kam, :boolean, default: false, null: false
    execute "UPDATE users SET kam = TRUE, admin = FALSE WHERE poste = 'KAM'"
    execute "UPDATE users SET poste = NULL WHERE poste IN ('KAM', 'AM')"
  end
end
