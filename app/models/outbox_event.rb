class OutboxEvent < ApplicationRecord
  MAX_ATTEMPTS = 10

  scope :unprocessed, -> { where(processed_at: nil) }
  scope :ready, ->(now = Time.current) { unprocessed.where(available_at: ..now, attempts: ...MAX_ATTEMPTS) }
  scope :dead, -> { unprocessed.where(attempts: MAX_ATTEMPTS..) }

  def self.config_key(version_id) = "flag_config.changed:#{version_id}"

  def processed? = processed_at.present?
end
