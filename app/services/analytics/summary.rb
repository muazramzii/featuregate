module Analytics
  # Aggregates for one environment, optionally narrowed to one flag.
  class Summary
    CACHE_TTL = 60.seconds
    Totals = Data.define(:count, :errors, :average_latency_ms) do
      def error_rate = count.zero? ? 0.0 : errors.fdiv(count)
    end

    attr_reader :range

    # Environment-wide results are cached briefly. A configuration change bumps
    # the generation through the outbox, which drops them early.
    def self.expire(environment_id)
      Rails.cache.write(generation_key(environment_id), SecureRandom.hex(4), expires_in: 1.day)
    end

    def self.generation_key(environment_id) = "analytics/generation/#{environment_id}"

    def initialize(environment, range:, config: nil)
      @environment = environment
      @range = range
      @config = config
    end

    def totals
      data = rows
      count = data.sum { |row| row[:count] }
      Totals.new(count: count, errors: data.sum { |row| row[:errors] },
        average_latency_ms: count.zero? ? nil : data.sum { |row| row[:latency] }.fdiv(count))
    end

    # [[slot, count], ...] with empty slots filled in.
    def timeline
      counts = rows.group_by { |row| row[:slot] }.transform_values { |group| group.sum { |row| row[:count] } }
      range.slots.map { |slot| [ slot, counts.fetch(slot.to_i, 0) ] }
    end

    def by_variant = breakdown(:variant)

    def by_reason = breakdown(:reason)

    def by_flag
      breakdown(:config).first(10).then do |pairs|
        flags = FlagConfig.where(id: pairs.map(&:first)).includes(:feature_flag).index_by(&:id)
        pairs.filter_map { |id, count| [ flags[id].feature_flag, count ] if flags[id] }
      end
    end

    private

    def breakdown(field)
      rows.group_by { |row| row[field] }.transform_values { |group| group.sum { |row| row[:count] } }.sort_by { |key, count| [ -count, key.to_s ] }
    end

    def rows
      @rows ||= Rails.cache.fetch(cache_key, expires_in: CACHE_TTL) { query }
    end

    def cache_key
      generation = Rails.cache.read(self.class.generation_key(@environment.id)) || "0"
      [ "analytics", @environment.id, @config&.id || "all", range.key, range.starts_at.to_i, generation ].join("/")
    end

    def query
      slot = range.unit == :hour ? "bucket_start" : "date_trunc('day', bucket_start)"
      scope = EvaluationBucket.joins(:flag_config).where(flag_configs: { environment_id: @environment.id }, bucket_start: range.starts_at..)
      scope = scope.where(flag_config_id: @config.id) if @config
      scope.group(Arel.sql(slot), :flag_config_id, :variant_key, :reason)
        .pluck(Arel.sql(slot), :flag_config_id, :variant_key, :reason, Arel.sql("SUM(count)"), Arel.sql("SUM(error_count)"), Arel.sql("SUM(latency_sum_ms)"))
        .map do |time, config_id, variant, reason, count, errors, latency|
          { slot: time.to_i, config: config_id, variant: variant, reason: reason, count: count.to_i, errors: errors.to_i, latency: latency.to_f }
        end
    end
  end
end
