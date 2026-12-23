module Snapshots
  # A snapshot is the complete, self-describing configuration of one flag in
  # one environment. Nothing reaches flag_versions without passing through here.
  class Validator
    SCHEMA = 1
    MAX_RULES = 20
    MAX_BYTES = 128.kilobytes
    SALT_FORMAT = /\A[0-9a-f]{32}\z/
    KEYS = %w[default_variation default_weights enabled off_variation rules salt schema value_type variations].freeze
    RULE_KEYS = %w[conditions id name serve].freeze

    def self.validate!(snapshot, flag:)
      errors = new(snapshot, flag: flag).errors
      raise DomainError::Invalid, errors if errors.any?
    end

    def initialize(snapshot, flag:)
      @snapshot = snapshot
      @flag = flag
    end

    def errors
      return [ "Configuration has missing or unexpected fields." ] unless @snapshot.is_a?(Hash) && @snapshot.keys.sort == KEYS
      return [ "Configuration is larger than #{MAX_BYTES / 1024} KB." ] if JSON.generate(@snapshot).bytesize > MAX_BYTES

      variation_errors.presence || (basic_errors + default_errors + rule_errors + segment_scope_errors)
    end

    private

    def variation_keys
      @variation_keys ||= @snapshot["variations"].map { |variation| variation["key"] }
    end

    # Every variation must be one that exists on this flag, with that exact value.
    def variation_errors
      variations = @snapshot["variations"]
      return [ "Configuration needs at least one variation." ] unless variations.is_a?(Array) && variations.any?

      known = @flag.flag_variations.to_h { |variation| [ variation.key, variation.value ] }
      problems = variations.reject do |variation|
        variation.is_a?(Hash) && variation.keys.sort == %w[key value] && known.key?(variation["key"]) &&
          known[variation["key"]] == variation["value"]
      end
      return [ "Configuration mentions variations that do not match this flag." ] if problems.any?

      variation_keys.uniq.size == variation_keys.size ? [] : [ "Configuration lists a variation twice." ]
    end

    def basic_errors
      problems = []
      problems << "Unsupported configuration format." unless @snapshot["schema"] == SCHEMA
      problems << "Enabled must be true or false." unless [ true, false ].include?(@snapshot["enabled"])
      problems << "Value type does not match this flag." unless @snapshot["value_type"] == @flag.value_type
      problems << "Rollout salt is malformed." unless @snapshot["salt"].is_a?(String) && @snapshot["salt"].match?(SALT_FORMAT)
      problems
    end

    def default_errors
      problems = []
      problems << "Choose an existing variation to serve when the flag is off." unless variation_keys.include?(@snapshot["off_variation"])
      problems << "Choose an existing default variation." unless variation_keys.include?(@snapshot["default_variation"])
      problems.concat(Weights.errors(@snapshot["default_weights"], variation_keys)) unless @snapshot["default_weights"].nil?
      problems
    end

    def rule_errors
      rules = @snapshot["rules"]
      return [ "Rules must be a list." ] unless rules.is_a?(Array)
      return [ "Use at most #{MAX_RULES} rules." ] if rules.size > MAX_RULES
      return [ "Rules have missing or unexpected fields." ] unless rules.all? { |rule| rule.is_a?(Hash) && rule.keys.sort == RULE_KEYS }

      problems = rules.each_with_index.flat_map do |rule, index|
        single_rule_errors(rule).map { |problem| "Rule #{index + 1}: #{problem}" }
      end
      ids = rules.map { |rule| rule["id"] }
      problems << "Each rule needs its own id." if ids.uniq.size != ids.size || ids.any? { |id| !id.to_s.match?(/\A[a-z0-9_-]{1,40}\z/) }
      problems
    end

    def single_rule_errors(rule)
      problems = []
      problems << "Give the rule a name of at most 120 characters." unless rule["name"].is_a?(String) && rule["name"].strip.length.between?(1, 120)
      problems.concat(ConditionRules.new(rule["conditions"], segments_allowed: true).errors)
      problems.concat(serve_errors(rule["serve"]))
      problems
    end

    def serve_errors(serve)
      return [ "Choose what the rule serves." ] unless serve.is_a?(Hash) && serve.size == 1

      if serve.key?("variation")
        variation_keys.include?(serve["variation"]) ? [] : [ "Choose an existing variation to serve." ]
      elsif serve.key?("weights")
        Weights.errors(serve["weights"], variation_keys)
      else
        [ "Choose what the rule serves." ]
      end
    end

    def segment_scope_errors
      pins = Snapshots.segment_pins(@snapshot)
      return [] if pins.empty?

      known = SegmentVersion.joins(:segment).where(id: pins.map { |pin| pin["segment_version_id"] }, segments: { project_id: @flag.project_id })
        .pluck(:id, "segments.key", :version_number).to_h { |id, key, number| [ id, [ key, number ] ] }
      mismatched = pins.reject { |pin| known[pin["segment_version_id"]] == [ pin["segment_key"], pin["segment_version"] ] }
      mismatched.any? ? [ "Configuration refers to a segment that does not belong to this project." ] : []
    end
  end
end
