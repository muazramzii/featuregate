class Segment < ApplicationRecord
  include Keyed

  belongs_to :project
  has_many :segment_versions, dependent: :restrict_with_error

  validates :key, uniqueness: { scope: :project_id }
  validates :description, length: { maximum: 2000 }

  scope :active, -> { where(archived_at: nil) }

  delegate :organization_id, :organization, to: :project

  def archived? = archived_at.present?

  def latest_version
    segment_versions.max_by(&:version_number)
  end

  # Configs whose *current* version pins any version of this segment.
  def using_configs
    FlagConfig.joins(:current_version, :feature_flag).where(project_id: project_id)
      .where(<<~SQL.squish, segment_key: key)
        EXISTS (
          SELECT 1 FROM jsonb_array_elements(flag_versions.snapshot->'rules') AS rule,
                        jsonb_array_elements(rule->'conditions') AS condition
          WHERE condition->>'type' = 'segment' AND condition->>'segment_key' = :segment_key
        )
      SQL
  end
end
