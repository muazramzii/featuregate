module Snapshots
  # Plain-language descriptions of configuration, shared by the targeting page,
  # change request reviews and the audit log.
  module Describer
    module_function

    def condition(condition, redact: false)
      if condition["type"] == "segment"
        return "in segment #{condition['segment_key']} (v#{condition['segment_version']})"
      end

      label = ConditionRules::OPERATOR_LABELS.fetch(condition["operator"])
      return "#{condition['attribute']} #{condition['value'] ? 'exists' : 'does not exist'}" if condition["operator"] == "exists"

      "#{condition['attribute']} #{label} #{operand(condition['value'], redact: redact)}"
    end

    def operand(value, redact: false)
      items = Array.wrap(value)
      return "[#{items.size} #{'value'.pluralize(items.size)} hidden]" if redact

      items.map { |item| item.is_a?(String) ? "\"#{item}\"" : item.to_s }.join(", ")
    end

    def serve(serve, keys: [])
      serve["variation"] || weights(serve["weights"], keys: keys)
    end

    # JSONB does not keep the order of keys, so callers that know the variations
    # pass them to get "10% on, 90% off" in the order people see elsewhere.
    def weights(weights, keys: [])
      weights.slice(*(keys | weights.keys)).map { |key, points| "#{Weights.percent(points)}% #{key}" }.join(", ")
    end

    def default(snapshot)
      snapshot["default_weights"] ? weights(snapshot["default_weights"], keys: variation_keys(snapshot)) : snapshot["default_variation"]
    end

    def variation_keys(snapshot) = snapshot["variations"].pluck("key")

    def rule(rule, keys: [], redact: false)
      conditions = rule["conditions"].map { |item| condition(item, redact: redact) }.join(" and ")
      "#{rule['name']}: if #{conditions}, serve #{serve(rule['serve'], keys: keys)}"
    end

    # What the audit log keeps. Operands can be customer identifiers, so the
    # log records that a condition exists and how many values it has, not them.
    def audit_summary(version)
      snapshot = version.snapshot
      {
        "version" => version.version_number,
        "enabled" => snapshot["enabled"],
        "default" => default(snapshot),
        "off_variation" => snapshot["off_variation"],
        "rules" => snapshot["rules"].map { |item| rule(item, keys: variation_keys(snapshot), redact: true) }
      }
    end
  end
end
