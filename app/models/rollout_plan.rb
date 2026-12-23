class RolloutPlan < ApplicationRecord
  STATES = %w[pending_approval active completed cancelled rejected stale].freeze
  OPEN_STATES = %w[pending_approval active].freeze
  MAX_STEPS = 10

  belongs_to :flag_config
  belongs_to :expected_version, class_name: "FlagVersion"
  belongs_to :created_by, class_name: "User"
  belongs_to :reviewer, class_name: "User", optional: true
  has_many :rollout_steps, -> { order(:sequence) }, dependent: :restrict_with_error, inverse_of: :rollout_plan

  validates :state, inclusion: { in: STATES }
  validates :reason, presence: true, length: { maximum: 1000 }

  scope :open, -> { where(state: OPEN_STATES) }

  delegate :organization_id, :organization, :environment, :feature_flag, to: :flag_config

  STATES.each { |name| define_method(:"#{name}?") { state == name } }

  def open? = OPEN_STATES.include?(state)

  def next_step = rollout_steps.find(&:pending?)
end
