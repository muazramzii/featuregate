module Snapshots
  # What a variation may hold for each flag type.
  module TypedValue
    MAX_BYTES = 8.kilobytes
    MAX_DEPTH = 10

    EXPECTATIONS = {
      "boolean" => "must be true or false",
      "string" => "must be text of at most 8 KB",
      "number" => "must be a finite number",
      "json" => "must be a JSON object or array of at most 8 KB, nested no deeper than #{MAX_DEPTH} levels"
    }.freeze

    module_function

    def valid?(value, type)
      case type
      when "boolean" then value == true || value == false
      when "string" then value.is_a?(String) && value.valid_encoding? && value.bytesize <= MAX_BYTES
      when "number" then value.is_a?(Integer) || (value.is_a?(Float) && value.finite?)
      when "json" then (value.is_a?(Hash) || value.is_a?(Array)) && bounded_json?(value)
      else false
      end
    end

    def expectation(type) = EXPECTATIONS.fetch(type)

    # Turns text from a form field into a typed value.
    def parse(raw, type)
      value =
        case type
        when "boolean" then { "true" => true, "false" => false }[raw.to_s.strip]
        when "string" then raw.to_s
        when "number" then parse_number(raw)
        when "json" then parse_json(raw)
        end
      raise DomainError::Invalid, "Value #{expectation(type)}." unless valid?(value, type)

      value
    end

    def parse_number(raw)
      text = raw.to_s.strip
      text.match?(/\A-?\d+\z/) ? Integer(text, 10) : Float(text, exception: false)
    end

    def parse_json(raw)
      JSON.parse(raw.to_s, max_nesting: MAX_DEPTH)
    rescue JSON::ParserError
      nil
    end

    def bounded_json?(value)
      JSON.generate(value, max_nesting: MAX_DEPTH).bytesize <= MAX_BYTES
    rescue JSON::JSONError
      false
    end
  end
end
