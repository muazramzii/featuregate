module Snapshots
  # Rollout weights in integer basis points. 10,000 basis points is 100%.
  module Weights
    TOTAL = 10_000

    module_function

    def errors(weights, variation_keys)
      return [ "Rollout weights must list at least one variation." ] unless weights.is_a?(Hash) && weights.any?

      problems = []
      unknown = weights.keys - variation_keys
      problems << "Rollout weights mention unknown variations: #{unknown.join(', ')}." if unknown.any?
      unless weights.values.all? { |weight| weight.is_a?(Integer) && weight.between?(0, TOTAL) }
        problems << "Rollout weights must be whole basis points between 0 and #{TOTAL}."
        return problems
      end
      problems << "Rollout weights must add up to 100%." unless weights.values.sum == TOTAL
      problems
    end

    # Splits traffic between one variation and the variation served to the rest.
    def split(target:, rest:, basis_points:)
      raise ArgumentError, "target and rest must differ" if target == rest

      { target => basis_points, rest => TOTAL - basis_points }
    end

    # "12.5" => 1250. Returns nil when the text is not a percentage with at
    # most two decimals, so no rounding is ever applied silently.
    def basis_points(percent)
      match = percent.to_s.strip.match(/\A(\d{1,3})(?:\.(\d{1,2}))?\z/)
      return if match.nil?

      points = (match[1].to_i * 100) + match[2].to_s.ljust(2, "0").to_i
      points if points <= TOTAL
    end

    def percent(basis_points)
      whole, fraction = basis_points.divmod(100)
      fraction.zero? ? whole.to_s : format("%d.%02d", whole, fraction).sub(/0\z/, "")
    end
  end
end
