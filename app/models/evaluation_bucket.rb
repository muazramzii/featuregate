class EvaluationBucket < ApplicationRecord
  belongs_to :flag_config

  COUNTER_KEY = %i[flag_config_id bucket_start variant_key reason].freeze
  INCREMENT = <<~SQL.squish.freeze
    count = evaluation_buckets.count + EXCLUDED.count,
    error_count = evaluation_buckets.error_count + EXCLUDED.error_count,
    latency_sum_ms = evaluation_buckets.latency_sum_ms + EXCLUDED.latency_sum_ms
  SQL

  # Atomic counter increments. Rows are merged and sorted first: PostgreSQL
  # rejects two updates to one row in a statement, and a stable lock order
  # stops concurrent batches from deadlocking.
  def self.increment!(rows)
    merged = rows.group_by { |row| row.values_at(*COUNTER_KEY) }.map do |key, group|
      COUNTER_KEY.zip(key).to_h.merge(
        count: group.sum { |row| row[:count] },
        error_count: group.sum { |row| row[:error_count] },
        latency_sum_ms: group.sum { |row| row[:latency_sum_ms] }.round(3)
      )
    end
    return if merged.empty?

    sorted = merged.sort_by { |row| [ row[:flag_config_id], row[:bucket_start], row[:variant_key], row[:reason] ] }
    upsert_all(sorted, unique_by: COUNTER_KEY, on_duplicate: Arel.sql(INCREMENT), record_timestamps: false)
  end
end
