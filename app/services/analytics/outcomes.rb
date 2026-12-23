module Analytics
  # Stores how often each variation worked or failed in the application. An SDK
  # sends totals, not single events. The report id is claimed once per
  # environment, so a report that is delivered twice counts once.
  class Outcomes
    MAX_ENTRIES = 500
    MAX_COUNT = 1_000_000
    Receipt = Data.define(:accepted, :rejected, :duplicate)

    def self.valid_report_id?(value) = value.is_a?(String) && value.match?(Telemetry::EVENT_ID_FORMAT)

    def initialize(environment, now: Time.current)
      @environment = environment
      @now = now
    end

    def ingest(report_id:, entries:)
      configs = Telemetry.config_ids(@environment, entries)
      valid, invalid = entries.partition { |entry| valid?(entry, configs) }

      OutcomeBucket.transaction do
        next Receipt.new(accepted: 0, rejected: invalid.size, duplicate: true) if MetricReceipt.claim(@environment, [ report_id ], now: @now).empty?

        OutcomeBucket.increment!(valid.map { |entry| row(entry, configs) })
        Receipt.new(accepted: valid.size, rejected: invalid.size, duplicate: false)
      end
    end

    private

    def valid?(entry, configs)
      return false unless entry.is_a?(Hash)

      _, variations = configs[entry["flag_key"]]
      counts = entry.values_at("ok", "errors")
      variations.present? && variations.include?(entry["variation_key"]) && counts.all? { |count| count.is_a?(Integer) && count.between?(0, MAX_COUNT) } && counts.sum.positive?
    end

    def row(entry, configs)
      { flag_config_id: configs[entry["flag_key"]].first, bucket_start: @now.utc.beginning_of_minute, variant_key: entry["variation_key"],
        ok_count: entry["ok"], error_count: entry["errors"] }
    end
  end
end
