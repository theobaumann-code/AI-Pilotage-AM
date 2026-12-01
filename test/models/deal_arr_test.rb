require "test_helper"

# The ARR estimated by Analytics on a HubSpot deal, and the threshold under which it is excluded on its own.
class DealArrTest < ActiveSupport::TestCase
  def arr(total, sante, prevoyance)
    DealArr.from("arr_total" => total, "arr_sante" => sante, "arr_prevoyance" => prevoyance)
  end

  test "holds both risks to 4 800 €, a single one to 3 000 €, and keeps a deal not estimated" do
    assert arr("4799", "3000", "1799").below_threshold?
    assert_not arr("4800", "3000", "1800").below_threshold?
    assert arr("2999", "2999", "0").below_threshold?, "Santé only"
    assert_not arr("3000", "", "3000").below_threshold?, "Prévoyance only"
    assert_not arr(nil, nil, nil).below_threshold?
    assert_not arr("n/a", nil, nil).estimated?, "an unreadable amount counts as not estimated"
    assert_equal({ "Prévoyance" => 3000.0 }, arr("3000", "0", "3000").risks)
    assert_equal 3_000, arr("0", "0", "0").threshold
  end
end
