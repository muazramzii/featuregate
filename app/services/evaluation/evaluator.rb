module Evaluation
  # Pure function from (snapshot, context) to a decision. It performs no I/O and
  # keeps no state, so the API, the dashboard preview and the tests all exercise
  # exactly the same code.
  class Evaluator
    Decision = Data.define(:variation_key, :value, :reason, :rule_id, :trace)

    def initialize(snapshot:, segments:, project_id:, flag_key:, environment_key:)
      @snapshot = snapshot
      @segments = segments
      @identity = { project_id: project_id, flag_key: flag_key, environment_key: environment_key, salt: snapshot["salt"] }
      @values = snapshot["variations"].to_h { |variation| [ variation["key"], variation["value"] ] }
    end

    def call(context, archived: false)
      @trace = []
      return decide(@snapshot["off_variation"], "OFF") if archived || !@snapshot["enabled"]

      @snapshot["rules"].each do |rule|
        matched = rule["conditions"].all? { |condition| matches?(condition, context) }
        @trace << { rule: rule["name"], matched: matched }
        return serve(rule, context) if matched
      end
      default(context)
    end

    private

    def decide(variation_key, reason, rule: nil)
      Decision.new(variation_key: variation_key, value: @values.fetch(variation_key), reason: reason, rule_id: rule&.fetch("id"), trace: @trace)
    end

    def serve(rule, context)
      if rule["serve"].key?("variation")
        by_segment = rule["conditions"].any? { |condition| condition["type"] == "segment" }
        return decide(rule["serve"]["variation"], by_segment ? "SEGMENT_MATCH" : "TARGET_MATCH", rule: rule)
      end

      roll_out(rule["serve"]["weights"], context, rule: rule)
    end

    def default(context)
      return decide(@snapshot["default_variation"], "DEFAULT") if @snapshot["default_weights"].nil?

      roll_out(@snapshot["default_weights"], context)
    end

    # Without a targeting key there is nothing stable to hash, so the default
    # variation is served instead of a random one.
    def roll_out(weights, context, rule: nil)
      return decide(@snapshot["default_variation"], "DEFAULT", rule: rule) if context.targeting_key.nil?

      bucket = Bucketer.bucket(**@identity, targeting_key: context.targeting_key)
      @trace << { bucket: bucket, weights: weights }
      decide(Bucketer.choose(bucket, weights: weights, variations: @snapshot["variations"]), "ROLLOUT", rule: rule)
    end

    def matches?(condition, context)
      return in_segment?(condition, context) if condition["type"] == "segment"

      name, operator, expected = condition.values_at("attribute", "operator", "value")
      return context.key?(name) == expected if operator == "exists"
      return false unless context.key?(name)

      compare(operator, context[name], expected)
    end

    def in_segment?(condition, context)
      @segments.fetch(condition["segment_version_id"]).all? { |item| matches?(item, context) }
    end

    def compare(operator, actual, expected)
      case operator
      when "equals" then same?(actual, expected)
      when "not_equals" then !same?(actual, expected)
      when "in" then expected.any? { |item| same?(actual, item) }
      when "not_in" then expected.none? { |item| same?(actual, item) }
      when "gt" then actual.is_a?(Numeric) && actual > expected
      when "gte" then actual.is_a?(Numeric) && actual >= expected
      when "lt" then actual.is_a?(Numeric) && actual < expected
      when "lte" then actual.is_a?(Numeric) && actual <= expected
      else raise ArgumentError, "unsupported operator #{operator}"
      end
    end

    # No coercion: the string "5" is not the number 5. 5 and 5.0 are equal.
    def same?(actual, expected)
      (actual.is_a?(Numeric) && expected.is_a?(Numeric) || actual.class == expected.class) && actual == expected
    end
  end
end
