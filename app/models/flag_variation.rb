class FlagVariation < ApplicationRecord
  MAX_PER_FLAG = 20

  belongs_to :feature_flag

  # Keys and values are frozen on creation: every snapshot that mentions a
  # variation has to keep meaning the same thing.
  attr_readonly :key, :value, :feature_flag_id

  validates :key, presence: true, length: { maximum: 64 }, format: { with: Keyed::KEY_FORMAT },
    uniqueness: { scope: :feature_flag_id }
  validates :name, length: { maximum: 120 }
  validate :value_matches_flag_type, on: :create

  scope :available, -> { where(archived_at: nil) }

  def referenced?
    FlagVersion.joins(:flag_config)
      .where(flag_configs: { feature_flag_id: feature_flag_id })
      .exists?([ "flag_versions.snapshot @> ?::jsonb", { variations: [ { key: key } ] }.to_json ])
  end

  def to_snapshot = { "key" => key, "value" => value }

  private

  def value_matches_flag_type
    return if feature_flag.nil? || Snapshots::TypedValue.valid?(value, feature_flag.value_type)

    errors.add(:value, Snapshots::TypedValue.expectation(feature_flag.value_type))
  end
end
