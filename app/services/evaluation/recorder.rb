module Evaluation
  # Adds results to hourly counters. Only the flag, variation, reason and
  # timing are kept; the context never reaches this class.
  module Recorder
    module_function

    def record(results, latency_ms:, at: Time.current)
      known = results.select(&:config_id)
      return if known.empty?

      share = latency_ms.fdiv(results.size)
      rows = known.map do |result|
        {
          flag_config_id: result.config_id, bucket_start: at.utc.beginning_of_hour, variant_key: result.variation_key.to_s,
          reason: result.reason, count: 1, error_count: result.error? ? 1 : 0, latency_sum_ms: share
        }
      end
      EvaluationBucket.quick_transaction { EvaluationBucket.increment!(rows) }
    rescue ActiveRecord::ActiveRecordError => error
      # Losing a counter is acceptable. Failing a flag evaluation is not.
      Rails.error.report(error, handled: true, context: { metric: "evaluation_buckets" })
    end
  end
end
