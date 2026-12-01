require "test_helper"

# The poste is the role a user holds in the organisation (AM, KAM, TL AM, TL Customer Care, Head of CSM, CSM). It
# drives account ceilings and portfolios, never the access to the site.
class UserPosteTest < ActiveSupport::TestCase
  def after_teardown
    super
    clear_user_schema_caches if @changed_users_schema
  end

  def user(attrs = {})
    @i = (@i || 0) + 1
    User.create!({ email: "poste#{@i}@example.com", name: "Poste #{@i}", active: true }.merge(attrs))
  end

  test "TL AM comes with admin access by default, TL Customer Care with user access" do
    tl = user(role: "TL AM")
    assert_equal [ :tl_am, "TL AM", true ], [ tl.role, tl.role_label, tl.admin? ]

    cc = user(role: "TL Customer Care")
    assert_equal [ :tl_csm, "TL Customer Care", false, false ], [ cc.role, cc.role_label, cc.admin?, cc.read_only? ]
  end

  test "taking admin away from a TL AM keeps them TL AM, giving it to a TL Customer Care keeps them TL Customer Care" do
    tl_am = user(role: "TL AM")
    tl_am.update!(admin: false)
    assert_equal [ "TL AM", false ], [ tl_am.reload.poste, tl_am.admin? ]

    cc = user(role: "TL Customer Care")
    cc.update!(access: "Admin")
    assert_equal [ "TL Customer Care", true ], [ cc.reload.poste, cc.admin? ]
  end

  test "ceilings of accounts by role" do
    assert_equal 54, user.account_limit
    assert_equal 35, user(role: "KAM").account_limit
    assert_equal 35, user(role: "KAM", access: "Admin").account_limit, "the access doesn't change the ceiling"
    assert_equal 9, user(role: "TL AM").account_limit
    assert_equal 24, user(role: "TL Customer Care").account_limit
    assert_equal 54, user(access: "Admin").account_limit, "an admin without a role has the default"
  end

  test "a User Care Expert follows 40 accounts as CSM, none as AM, and is never anyone's AM" do
    uce = user(role: "User Care Expert")
    assert_equal [ :user_care_expert, true ], [ uce.role, uce.read_only? ], "a lecteur by default, like a CSM"
    assert_equal 0, uce.account_limit
    assert_equal 40, PortfolioSuivi.new("csm").account_limit(uce.role)
    assert_equal 0, PortfolioSuivi.new("am").account_limit(uce.role)
    assert_includes User::CSM_PORTFOLIO_ROLES, :user_care_expert
    assert_not_includes User::PORTFOLIO_ROLES, :user_care_expert

    uce.update!(access: "Utilisateur")
    assert_not_includes User.assignable, uce, "even with user access, a User Care Expert is no one's AM"
    assert_equal [ 40, "User Care Expert" ], [ Projection::Recruit.new(suivi: "csm", role: "User Care Expert").account_limit, Projection::Recruit::CSM_ROLES.key(:user_care_expert) ]
    assert_not Projection::Recruit.new(suivi: "am", role: "User Care Expert", name: "X").valid?, "no User Care Expert recruit on the AM side"
  end

  test "a lecteur may hold any role" do
    reader = user(role: "TL AM", access: "Lecteur")
    assert reader.read_only?
    assert_equal :tl_am, reader.role
  end

  test "the migration gives today's users a role without changing anyone's rights" do
    @changed_users_schema = true
    require Rails.root.join("db/migrate/20261116100000_split_role_from_access_on_users")
    migration = SplitRoleFromAccessOnUsers.new
    ActiveRecord::Migration.suppress_messages { migration.down }
    clear_user_schema_caches

    insert = ->(email, admin:, kam:, reader:, poste: nil) do
      User.connection.execute(User.sanitize_sql([ <<~SQL, email, email, admin, kam, reader, poste ]))
        INSERT INTO users (email, name, admin, kam, reader, poste, active, created_at, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, TRUE, NOW(), NOW())
      SQL
    end
    insert.("kam@ex.com", admin: false, kam: true, reader: false)
    insert.("am@ex.com", admin: false, kam: false, reader: false)
    insert.("admin@ex.com", admin: true, kam: false, reader: false)
    insert.("reader@ex.com", admin: false, kam: false, reader: true)
    insert.("tlam@ex.com", admin: true, kam: false, reader: false, poste: "TL AM")
    insert.("tlcc@ex.com", admin: false, kam: false, reader: false, poste: "TL Customer Care")

    ActiveRecord::Migration.suppress_messages { migration.up }
    clear_user_schema_caches

    got = User.where(email: %w[kam@ex.com am@ex.com admin@ex.com reader@ex.com tlam@ex.com tlcc@ex.com])
              .to_h { |u| [ u.email, [ u.poste, u.access ] ] }
    assert_equal({ "kam@ex.com" => [ "KAM", "Admin" ], "am@ex.com" => [ "AM", "Utilisateur" ],
                   "admin@ex.com" => [ nil, "Admin" ], "reader@ex.com" => [ nil, "Lecteur" ],
                   "tlam@ex.com" => [ "TL AM", "Admin" ], "tlcc@ex.com" => [ "TL Customer Care", "Utilisateur" ] }, got)
    assert_not User.column_names.include?("kam")
  end

  private

  # This test changes users inside a transaction. PostgreSQL invalidates prepared
  # SELECT * plans both on the change and on rollback, including other connections.
  def clear_user_schema_caches
    User.connection_pool.connections.each(&:clear_cache!)
    User.reset_column_information
  end

  test "KAM Junior and KAM Senior are KAMs, with their own ARR tier" do
    [ User::POSTE_KAM_JUNIOR, User::POSTE_KAM_SENIOR ].each do |poste|
      user = User.create!(email: "#{poste.parameterize}@sidecare.com", name: poste, poste: poste)
      assert user.kam?
      assert_equal [ User::POSTE_KAM, 35, 0 ], [ user.team_label, user.account_limit, PortfolioSuivi.new("csm").account_limit(user.role) ]
      assert_includes User.managers, user
      assert_includes User::PORTFOLIO_ROLES, user.role
      assert_equal poste, ArrTier.label(user.effective_arr_tier)
    end
  end
end
