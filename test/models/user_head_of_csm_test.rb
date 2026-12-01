require "test_helper"

# "Head of CSM": admin access by default, a ceiling of 4 accounts, sits with the AMs in the Équipe filters.
class UserHeadOfCsmTest < ActiveSupport::TestCase
  def user(attrs = {})
    @i = (@i || 0) + 1
    User.create!({ email: "head#{@i}@example.com", name: "Head #{@i}", active: true }.merge(attrs))
  end

  test "Head of CSM = admin access by default, 4 accounts max, sits with the AMs" do
    head = user(role: "Head of CSM")
    assert head.admin?
    assert head.privileged?
    assert_not head.kam?
    assert_equal [ :head_csm, "Head of CSM", 4 ], [ head.role, head.role_label, head.account_limit ]
    assert_equal "AM", head.team_label
  end

  test "moving away from Head of CSM keeps the access, losing admin keeps the role" do
    head = user(role: "Head of CSM")
    head.update!(role: "AM")
    assert_equal [ :am_small, true ], [ head.role, head.admin? ]

    other = user(role: "Head of CSM")
    other.update!(admin: false)
    assert_equal [ :head_csm, false ], [ other.reload.role, other.admin? ]
  end
end
