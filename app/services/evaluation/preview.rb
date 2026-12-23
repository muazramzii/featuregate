module Evaluation
  # Tries a snapshot against a sample context from the dashboard. It uses the
  # same evaluator as the API and writes nothing: no metrics, no context.
  class Preview
    MAX_BYTES = 16.kilobytes
    Result = Data.define(:decision, :error, :variation_keys) do
      def initialize(decision: nil, error: nil, variation_keys: []) = super

      def ok? = error.nil?
    end

    def self.call(snapshot:, config:, json:)
      raise Context::Invalid, "the sample is larger than #{MAX_BYTES / 1024} KB" if json.to_s.bytesize > MAX_BYTES

      context = Context.parse(JSON.parse(json.presence || "{}", max_nesting: 3))
      decision = Evaluator.new(snapshot: snapshot, segments: Snapshots.pinned_segments(snapshot), project_id: config.project_id,
        flag_key: config.feature_flag.key, environment_key: config.environment.key).call(context, archived: config.feature_flag.archived?)
      Result.new(decision: decision, variation_keys: snapshot["variations"].pluck("key"))
    rescue JSON::ParserError
      Result.new(error: "The sample context is not valid JSON.")
    rescue Context::Invalid => error
      Result.new(error: "Sample context: #{error.message}.")
    end
  end
end
