class RolloutPlan < ApplicationRecord
  STATES = %w[pending_approval active paused completed cancelled rejected stale reverted].freeze
  OPEN_STATES = %w[pending_approval active paused].freeze
  # Nothing happens to these until a person decides.
  WAITING_STATES = %w[pending_approval paused].freeze
  MAX_STEPS = 10

  belongs_to :flag_config
  belongs_to :expected_version, class_name: "FlagVersion"
  belongs_to :created_by, class_name: "User"
  belongs_to :reviewer, class_name: "User", optional: true
  has_many :rollout_steps, -> { order(:sequence) }, dependent: :restrict_with_error, inverse_of: :rollout_plan

  validates :state, inclusion: { in: STATES }
  validates :reason, presence: true, length: { maximum: 1000 }

  scope :open, -> { where(state: OPEN_STATES) }
  scope :watched, -> { where(state: "active").where.not(brake_action: nil).where(id: RolloutStep.where(state: "applied").select(:rollout_plan_id)) }

  delegate :organization_id, :organization, :environment, :feature_flag, to: :flag_config

  STATES.each { |name| define_method(:"#{name}?") { state == name } }

  def open? = OPEN_STATES.include?(state)

  def next_step = rollout_steps.find(&:pending?)

  def last_applied_step = rollout_steps.select(&:applied?).last

  # What everyone outside the rollout gets. JSONB doesn't keep the order of
  # keys, so the target has a column of its own.
  def resting_variation = rollout_steps.first.weights.keys.find { |key| key != target_variation }

  def brake? = brake_action.present?

  # What the brake sees in a running rollout or, once it has stopped it, what it
  # saw then.
  def brake_reading(now: Time.current)
    return unless brake?

    active? ? Releases::Brake.new(self).read(now: now) : Releases::Brake.reading_from(brake_evidence)
  end
end
