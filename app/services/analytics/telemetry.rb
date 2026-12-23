module Analytics
  # Counts evaluations an SDK served from its last-known cache while the API was
  # unreachable. Each event id is counted once per environment, so retried
  # deliveries are harmless.
  class Telemetry
    MAX_EVENTS = 500
    MAX_AGE = MetricReceipt::LIFETIME
    EVENT_ID_FORMAT = /\A[A-Za-z0-9_-]{8,64}\z/
    REASONS = %w[OFF TARGET_MATCH SEGMENT_MATCH ROLLOUT DEFAULT ERROR].freeze
    Outcome = Data.define(:accepted, :duplicates, :rejected)

    def initialize(environment, now: Time.current)
      @environment = environment
      @now = now
    end

    def ingest(events)
      configs = config_ids(events)
      valid, invalid = events.partition { |event| valid?(event, configs) }
      unique = valid.uniq { |event| event["event_id"] }
      fresh = []

      EvaluationBucket.transaction do
        claimed = claim(unique.pluck("event_id"))
        fresh = unique.select { |event| claimed.include?(event["event_id"]) }
        EvaluationBucket.increment!(fresh.map { |event| row(event, configs) })
      end
      Outcome.new(accepted: fresh.size, duplicates: valid.size - fresh.size, rejected: invalid.size)
    end

    private

    # { flag key => [config id, known variation keys] }, this environment only.
    def config_ids(events)
      keys = events.filter_map { |event| event["flag_key"] if event.is_a?(Hash) && event["flag_key"].is_a?(String) }.uniq
      FlagConfig.joins(:feature_flag).includes(feature_flag: :flag_variations)
        .where(environment_id: @environment.id, feature_flags: { key: keys })
        .to_h { |config| [ config.feature_flag.key, [ config.id, config.feature_flag.flag_variations.map(&:key) ] ] }
    end

    def valid?(event, configs)
      return false unless event.is_a?(Hash)

      _, variations = configs[event["flag_key"]]
      variations.present? && event["event_id"].is_a?(String) && event["event_id"].match?(EVENT_ID_FORMAT) &&
        REASONS.include?(event["reason"]) && variations.include?(event["variation_key"]) && time_of(event).present?
    end

    def time_of(event)
      return @now if event["occurred_at"].nil?

      time = Time.iso8601(event["occurred_at"].to_s)
      time if time.between?(@now - MAX_AGE, @now + 5.minutes)
    rescue ArgumentError
      nil
    end

    def claim(event_ids)
      return Set.new if event_ids.empty?

      rows = event_ids.sort.map { |id| { environment_id: @environment.id, event_id: id, expires_at: @now + MetricReceipt::LIFETIME } }
      MetricReceipt.insert_all(rows, unique_by: %i[environment_id event_id], returning: :event_id).rows.flatten.to_set
    end

    def row(event, configs)
      { flag_config_id: configs[event["flag_key"]].first, bucket_start: time_of(event).utc.beginning_of_hour, variant_key: event["variation_key"],
        reason: event["reason"], count: 1, error_count: event["reason"] == "ERROR" ? 1 : 0, latency_sum_ms: 0 }
    end
  end
end
