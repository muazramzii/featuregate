module Snapshots
  # SHA-256 over canonical JSON. PostgreSQL's jsonb reorders object keys and
  # rewrites numbers such as 1.0e+20, so keys are sorted and whole floats become
  # integers: the digest is the same before and after a round trip.
  module Checksum
    module_function

    def of(snapshot) = OpenSSL::Digest::SHA256.hexdigest(JSON.generate(canonical(snapshot)))

    def canonical(value)
      case value
      when Hash then value.map { |key, item| [ key.to_s, canonical(item) ] }.sort_by(&:first).to_h
      when Array then value.map { |item| canonical(item) }
      when Float then value.finite? && value == value.to_i ? value.to_i : value
      else value
      end
    end
  end
end
