module Evaluation
  # A validated evaluation context: an optional stable targeting key plus flat
  # scalar attributes. Contexts are never stored or logged.
  class Context
    class Invalid < StandardError; end

    MAX_ATTRIBUTES = 50
    MAX_STRING_BYTES = 1024
    MAX_TARGETING_KEY_BYTES = 256

    attr_reader :targeting_key, :attributes

    def self.parse(input)
      raise Invalid, "context must be an object" unless input.is_a?(Hash)

      new(input.transform_keys(&:to_s))
    end

    def initialize(input)
      raise Invalid, "context can have at most #{MAX_ATTRIBUTES} attributes" if input.size > MAX_ATTRIBUTES

      # An explicit null means the same as leaving the attribute out.
      @attributes = input.compact
      @attributes.each { |name, value| check(name, value) }
      @targeting_key = parse_targeting_key(@attributes["targeting_key"])
      @attributes = @attributes.except("targeting_key") if @targeting_key.nil?
      freeze
    end

    def key?(name) = attributes.key?(name)

    def [](name) = attributes[name]

    private

    def check(name, value)
      raise Invalid, "attribute names must be short identifiers" unless name.match?(Snapshots::ConditionRules::ATTRIBUTE_FORMAT)

      valid =
        case value
        when String then value.valid_encoding? && value.bytesize <= MAX_STRING_BYTES
        when Integer, true, false then true
        when Float then value.finite?
        else false
        end
      raise Invalid, "attribute #{name} must be a string, number or boolean of at most #{MAX_STRING_BYTES} bytes" unless valid
    end

    def parse_targeting_key(value)
      return if value.nil? || value == ""
      raise Invalid, "targeting_key must be a string" unless value.is_a?(String)
      raise Invalid, "targeting_key must be at most #{MAX_TARGETING_KEY_BYTES} bytes" if value.bytesize > MAX_TARGETING_KEY_BYTES

      value
    end
  end
end
