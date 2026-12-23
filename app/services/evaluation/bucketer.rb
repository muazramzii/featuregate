module Evaluation
  # Maps a targeting key to a stable bucket from 0 to 9999.
  #
  # Each field is written as "<byte length>:<bytes>," so that no two different
  # field lists can produce the same input ("ab" + "c" versus "a" + "bc").
  module Bucketer
    BUCKETS = 10_000

    module_function

    def bucket(project_id:, flag_key:, environment_key:, salt:, targeting_key:)
      input = [ project_id.to_s, flag_key, environment_key, salt, targeting_key ].map do |field|
        bytes = field.encode(Encoding::UTF_8).b
        "#{bytes.bytesize}:".b + bytes + ",".b
      end.join
      OpenSSL::Digest::SHA256.digest(input).unpack1("Q>") % BUCKETS
    end

    # Walks half-open intervals [0, w1), [w1, w1 + w2), ... in a fixed order.
    # Boolean flags always allocate true first, so growing a rollout from 10%
    # to 50% keeps everyone who was already in.
    def choose(bucket, weights:, variations:)
      upper = 0
      ordered(variations).each do |variation|
        upper += weights.fetch(variation["key"], 0)
        return variation["key"] if bucket < upper
      end
      raise ArgumentError, "weights do not cover bucket #{bucket}"
    end

    def ordered(variations)
      variations.sort_by.with_index { |variation, index| [ variation["value"] == true ? 0 : 1, index ] }
    end
  end
end
