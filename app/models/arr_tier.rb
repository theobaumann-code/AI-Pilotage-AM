# The tiers of ARR expected of an AM / KAM ("Onboarding en cours", capacity table). Each has a default amount that
# admins change (AppSetting#arr_tiers keeps only the amounts changed). A person takes their role's tier (BY_ROLE) unless
# given another (User#arr_tier), and the tier's amount unless given one of their own (User#expected_arr).
module ArrTier
  LABELS = { "am_small" => "AM Small Market", "am_mid" => "AM Mid Market", "am_senior" => "AM Senior",
             "kam_junior" => "KAM Junior", "kam" => "KAM", "kam_senior" => "KAM Senior" }.freeze
  KEYS = LABELS.keys.freeze
  DEFAULT_AMOUNTS = { "am_small" => 400_000, "am_mid" => 600_000, "am_senior" => 800_000,
                      "kam_junior" => 1_000_000, "kam" => 1_500_000, "kam_senior" => 2_000_000 }.freeze
  # A role's tier when the person has none of their own; the team leads have none.
  BY_ROLE = { am_small: "am_small", am_mid: "am_mid", am_senior: "am_senior", kam_junior: "kam_junior", kam: "kam", kam_senior: "kam_senior" }.freeze

  # { tier key => amount } as admins set them, the defaults otherwise.
  def self.amounts(setting = AppSetting.instance)
    DEFAULT_AMOUNTS.merge(setting.arr_tiers.to_h.slice(*KEYS).transform_values(&:to_i))
  end

  def self.label(key)
    LABELS[key]
  end
end
