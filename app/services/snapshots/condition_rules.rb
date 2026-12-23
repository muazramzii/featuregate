module Snapshots
  # Validates a list of AND conditions for a flag rule or a segment. Segments
  # may not refer to other segments, which rules out recursion entirely.
  class ConditionRules
    MAX_CONDITIONS = 10
    MAX_LIST = 200
    MAX_STRING_BYTES = 256
    ATTRIBUTE_FORMAT = /\A[a-zA-Z_][a-zA-Z0-9_.-]{0,63}\z/

    SCALAR_OPERATORS = %w[equals not_equals].freeze
    LIST_OPERATORS = %w[in not_in].freeze
    NUMERIC_OPERATORS = %w[gt gte lt lte].freeze
    ATTRIBUTE_OPERATORS = (SCALAR_OPERATORS + LIST_OPERATORS + NUMERIC_OPERATORS + %w[exists]).freeze

    OPERATOR_LABELS = {
      "equals" => "equals", "not_equals" => "does not equal", "in" => "is one of", "not_in" => "is not one of",
      "gt" => "is greater than", "gte" => "is at least", "lt" => "is less than", "lte" => "is at most",
      "exists" => "exists", "in_segment" => "is in segment"
    }.freeze

    ATTRIBUTE_KEYS = %w[attribute operator type value].freeze
    SEGMENT_KEYS = %w[operator segment_key segment_version segment_version_id type].freeze

    def initialize(conditions, segments_allowed:)
      @conditions = conditions
      @segments_allowed = segments_allowed
    end

    def errors
      return [ "Add at least one condition." ] unless @conditions.is_a?(Array) && @conditions.any?
      return [ "Use at most #{MAX_CONDITIONS} conditions." ] if @conditions.size > MAX_CONDITIONS

      @conditions.each_with_index.flat_map do |condition, index|
        problems_with(condition).map { |problem| "Condition #{index + 1}: #{problem}" }
      end
    end

    private

    def problems_with(condition)
      return [ "is not a valid condition." ] unless condition.is_a?(Hash)

      case condition["type"]
      when "attribute" then attribute_problems(condition)
      when "segment" then segment_problems(condition)
      else [ "has an unsupported type." ]
      end
    end

    def attribute_problems(condition)
      return [ "has unexpected fields." ] if condition.keys.sort != ATTRIBUTE_KEYS

      problems = []
      unless condition["attribute"].is_a?(String) && condition["attribute"].match?(ATTRIBUTE_FORMAT)
        problems << "needs an attribute name made of letters, numbers, dots, dashes or underscores."
      end
      problems << value_problem(condition["operator"], condition["value"])
      problems.compact
    end

    def value_problem(operator, value)
      case operator
      when *SCALAR_OPERATORS
        "needs a text, number or true/false value of at most #{MAX_STRING_BYTES} bytes." unless scalar?(value)
      when *LIST_OPERATORS
        unless value.is_a?(Array) && value.size.between?(1, MAX_LIST) && value.all? { |item| scalar?(item) }
          "needs between 1 and #{MAX_LIST} values of at most #{MAX_STRING_BYTES} bytes each."
        end
      when *NUMERIC_OPERATORS
        "needs a number to compare with." unless TypedValue.valid?(value, "number")
      when "exists"
        "needs true or false." unless [ true, false ].include?(value)
      else
        "uses an unsupported operator."
      end
    end

    def segment_problems(condition)
      return [ "cannot refer to another segment." ] unless @segments_allowed
      return [ "has unexpected fields." ] if condition.keys.sort != SEGMENT_KEYS
      return [ "uses an unsupported operator." ] unless condition["operator"] == "in_segment"
      return [] if condition["segment_key"].is_a?(String) &&
        condition.values_at("segment_version", "segment_version_id").all? { |number| number.is_a?(Integer) && number.positive? }

      [ "must pin a segment version." ]
    end

    def scalar?(value)
      case value
      when String then value.present? && value.valid_encoding? && value.bytesize <= MAX_STRING_BYTES
      when Integer, true, false then true
      when Float then value.finite?
      else false
      end
    end
  end
end
