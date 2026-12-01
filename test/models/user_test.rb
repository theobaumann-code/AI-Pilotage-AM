require "test_helper"

# A user's role in the organisation (poste) and their access to the site (Admin / Utilisateur / Lecteur) are two
# independent settings: the role never grants or removes rights, the access never changes the role.
class UserTest < ActiveSupport::TestCase
  def user(attrs = {})
    @i = (@i || 0) + 1
    User.create!({ email: "user#{@i}@example.com", name: "User #{@i}", active: true }.merge(attrs))
  end

  test "role and access are read separately" do
    kam_admin = user(role: "KAM", access: "Admin")
    kam = user(role: "KAM", access: "Utilisateur")
    am_reader = user(role: "AM", access: "Lecteur")

    assert_equal [ :kam, "KAM", "Admin" ], [ kam_admin.role, kam_admin.role_label, kam_admin.access ]
    assert_equal [ :kam, "KAM", "Utilisateur" ], [ kam.role, kam.role_label, kam.access ]
    assert_equal [ :am_small, "AM Small Market", "Lecteur" ], [ am_reader.role, am_reader.role_label, am_reader.access ]
  end

  test "only the Admin access is privileged, whatever the role" do
    assert user(role: "AM", access: "Admin").privileged?
    assert_not user(role: "KAM").privileged?, "a KAM is no longer an admin by being a KAM"
    assert_not user(role: "TL AM", access: "Utilisateur").privileged?
    assert_not user(access: "Lecteur").privileged?
  end

  test "managers (référents) are the admins and the KAMs, whatever the KAM's access" do
    kam = user(role: "KAM")
    admin = user(access: "Admin")
    am = user(role: "AM")
    assert kam.manager?
    assert admin.manager?
    assert_not am.manager?
    assert_includes User.managers, kam
    assert_includes User.managers, admin
    assert_not_includes User.managers, am
  end

  test "changing the role leaves the access alone, and the other way round" do
    tl = user(role: "TL AM")
    assert_equal "Admin", tl.access

    tl.update!(role: "AM")
    assert_equal [ :am_small, "Admin" ], [ tl.role, tl.access ]

    tl.update!(access: "Utilisateur")
    assert_equal [ :am_small, "Utilisateur" ], [ tl.reload.role, tl.access ]
  end

  test "at creation the access defaults from the role, unless one is given" do
    assert_equal "Admin", user(role: "TL AM").access
    assert_equal "Admin", user(role: "Head of CSM").access
    assert_equal "Lecteur", user(role: "CSM").access
    assert_equal "Utilisateur", user(role: "KAM").access
    assert_equal "Utilisateur", user(role: "TL AM", access: "Utilisateur").access
    assert_equal "Admin", user(role: "CSM", access: "Admin").access
  end

  test "someone created without a role is an AM, unless they come in as admin or lecteur" do
    assert_equal :am_small, user.role
    assert_nil user(admin: true).role
    assert_nil user(access: "Lecteur").role
    assert_nil user(role: "").role, "an explicitly blank role stays blank"
  end

  test "an unknown role means no role, an unknown access means Utilisateur" do
    u = user(role: "n'importe quoi", access: "Super-héros")
    assert_nil u.role
    assert_equal [ "Sans rôle", "Utilisateur" ], [ u.role_label, u.access ]

    u.poste = "Chef de tribu"
    assert_not u.valid?, "a poste written directly must still be a known role"
  end

  test "the AMs come in three roles, all in the AM team, the Senior with a smaller ceiling" do
    small, mid, senior = User::POSTES_AM.map { |poste| user(role: poste) }
    assert_equal [ :am_small, :am_mid, :am_senior ], [ small.role, mid.role, senior.role ]
    assert [ small, mid, senior ].all?(&:am?)
    assert_equal [ "AM" ] * 3, [ small, mid, senior ].map(&:team_label)
    assert_equal [ 54, 54, 45 ], [ small, mid, senior ].map { |u| PortfolioSuivi.new("am").account_limit(u.role) }
    assert_not user(role: "KAM").am?
  end

  test "the profile label combines the role and any non-ordinary access" do
    assert_equal "AM Small Market", user(role: "AM").profile_label, "the former AM is an AM Small Market"
    assert_equal "TL AM · Admin", user(role: "TL AM").profile_label
    assert_equal "CSM · Lecteur", user(role: "CSM").profile_label
    assert_equal "Admin", user(access: "Admin").profile_label
  end

  test "the Équipe a user sits in follows the role only" do
    assert_equal [ "AM", "KAM", "AM", "AM", "Sans rôle" ],
      [ user(role: "AM"), user(role: "KAM", access: "Admin"), user(role: "TL AM"), user(role: "TL Customer Care"),
        user(access: "Admin") ].map(&:team_label)
  end

  test "renaming an AM enqueues a Google Sheets sync, an unrelated save does not" do
    u = user(name: "Nom Initial")

    assert_enqueued_with(job: GoogleSheetsSyncJob) { u.update!(name: "Nom Modifié") }
    assert_no_enqueued_jobs(only: GoogleSheetsSyncJob) { u.touch }
  end
end
