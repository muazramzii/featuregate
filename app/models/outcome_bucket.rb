# How often the code behind a variation worked or failed, per minute, as the
# application reported it.
class OutcomeBucket < ApplicationRecord
  belongs_to :flag_config

  COUNTER_KEY = %i[flag_config_id bucket_start variant_key].freeze
  INCREMENT = <<~SQL.squish.freeze
    ok_count = outcome_buckets.ok_count + EXCLUDED.ok_count,
    error_count = outcome_buckets.error_count + EXCLUDED.error_count
  SQL

  # Merged and sorted for the same reasons as EvaluationBucket.increment!
  def self.increment!(rows)
    merged = rows.group_by { |row| row.values_at(*COUNTER_KEY) }.sort.map do |key, group|
      COUNTER_KEY.zip(key).to_h.merge(ok_count: group.sum { |row| row[:ok_count] }, error_count: group.sum { |row| row[:error_count] })
    end
    upsert_all(merged, unique_by: COUNTER_KEY, on_duplicate: Arel.sql(INCREMENT), record_timestamps: false) if merged.any?
  end
end
