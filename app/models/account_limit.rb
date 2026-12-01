# The ceiling of accounts one person can carry, by role, on each side ("am" / "csm") of "Attribution portefeuille".
# Each role has a default (User::ACCOUNT_LIMITS / User::CSM_ACCOUNT_LIMITS, else the side's default) that admins change
# in "Gestion des droits"; AppSetting#account_limits keeps only the ceilings changed. A user without a role always gets
# the side's default.
module AccountLimit
  SIDES = %w[am csm].freeze
  MAX = 1000

  def self.default_for(side, role)
    if side.to_s == "csm"
      User::CSM_ACCOUNT_LIMITS.fetch(role, User::CSM_DEFAULT_ACCOUNT_LIMIT)
    else
      User::ACCOUNT_LIMITS.fetch(role, User::DEFAULT_ACCOUNT_LIMIT)
    end
  end

  # { role (symbol) => ceiling } for every role on that side, as admins set them, the defaults otherwise.
  def self.table(side, setting = AppSetting.instance)
    overrides = setting.account_limits.to_h.fetch(side.to_s, {}).to_h
    User::ROLE_KEYS.values.index_with { |role| overrides.key?(role.to_s) ? overrides[role.to_s].to_i : default_for(side, role) }
  end

  def self.for(side, role, setting = AppSetting.instance)
    return default_for(side, nil) if role.nil?
    table(side, setting).fetch(role)
  end

  # The overrides to store from { side => { role key => value } } (form params): only the ceilings differing from
  # their default. Raises ArgumentError on a value that isn't a whole number in 0..MAX.
  def self.overrides_from(params)
    SIDES.index_with do |side|
      values = params.to_h.fetch(side, {}).to_h
      User::ROLE_KEYS.values.each_with_object({}) do |role, kept|
        next unless values.key?(role.to_s)
        raw = values[role.to_s].to_s.strip
        n = Integer(raw, 10, exception: false)
        raise ArgumentError, "Plafond invalide pour #{User::ROLE_KEYS.key(role)} (#{side.upcase}) : un nombre entre 0 et #{MAX}." unless n && n.between?(0, MAX)
        kept[role.to_s] = n unless n == default_for(side, role)
      end
    end.reject { |_, v| v.empty? }
  end
end
