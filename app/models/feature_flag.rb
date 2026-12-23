class FeatureFlag < ApplicationRecord
  include Keyed

  VALUE_TYPES = %w[boolean string number json].freeze
  LIFECYCLES = %w[active permanent deprecated archived].freeze
  EDITABLE_LIFECYCLES = %w[active permanent deprecated].freeze
  MAX_TAGS = 10

  belongs_to :project
  belongs_to :owner, class_name: "User", optional: true
  has_many :flag_variations, -> { order(:position, :id) }, dependent: :restrict_with_error, inverse_of: :feature_flag
  has_many :flag_configs, dependent: :restrict_with_error

  attr_readonly :value_type

  normalizes :tags, with: ->(tags) { Array(tags).map { |tag| tag.to_s.strip.downcase }.reject(&:blank?).uniq }

  validates :key, uniqueness: { scope: :project_id }
  validates :value_type, inclusion: { in: VALUE_TYPES }
  validates :lifecycle, inclusion: { in: LIFECYCLES }
  validates :description, length: { maximum: 2000 }
  validate :tags_are_short
  validate :owner_is_a_member, if: :owner_id_changed?

  scope :live, -> { where.not(lifecycle: "archived") }
  scope :search, ->(term) {
    pattern = "%#{sanitize_sql_like(term.to_s.strip)}%"
    where("feature_flags.key ILIKE :q OR feature_flags.name ILIKE :q OR feature_flags.description ILIKE :q", q: pattern)
  }
  # A flag is stale when it is meant to be temporary and no environment has
  # changed for the workspace's threshold. Permanent flags are exempt.
  scope :stale, ->(days) {
    where(lifecycle: %w[active deprecated]).where(<<~SQL.squish, days.to_i.days.ago)
      NOT EXISTS (
        SELECT 1 FROM flag_configs
        JOIN flag_versions ON flag_versions.flag_config_id = flag_configs.id
        WHERE flag_configs.feature_flag_id = feature_flags.id AND flag_versions.created_at >= ?
      )
    SQL
  }

  delegate :organization_id, :organization, to: :project

  def archived? = lifecycle == "archived"

  def boolean? = value_type == "boolean"

  def config_for(environment)
    flag_configs.find_by!(environment_id: environment.id)
  end

  # From development to production, the way a change normally travels.
  def configs_in_order
    flag_configs.includes(:environment, :current_version).sort_by { |config| [ Environment::KINDS.index(config.environment.kind), config.environment_id ] }
  end

  private

  def tags_are_short
    errors.add(:tags, "can have at most #{MAX_TAGS} entries") if tags.size > MAX_TAGS
    errors.add(:tags, "must each be 32 characters or fewer") if tags.any? { |tag| tag.length > 32 }
  end

  def owner_is_a_member
    return if owner_id.nil? || project.nil?
    return if Membership.exists?(organization_id: project.organization_id, user_id: owner_id)

    errors.add(:owner, "must be a member of this workspace")
  end
end
