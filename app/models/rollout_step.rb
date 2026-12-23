class RolloutStep < ApplicationRecord
  STATES = %w[pending applied cancelled].freeze

  belongs_to :rollout_plan
  belongs_to :applied_version, class_name: "FlagVersion", optional: true

  validates :state, inclusion: { in: STATES }

  # Only the first pending step of an active plan can run, so a late job can
  # never skip ahead of a manual step.
  scope :due, ->(now = Time.current) {
    joins(:rollout_plan).where(rollout_plans: { state: "active" }, state: "pending")
      .where(rollout_steps: { scheduled_at: ..now })
      .where(<<~SQL.squish)
        NOT EXISTS (
          SELECT 1 FROM rollout_steps earlier
          WHERE earlier.rollout_plan_id = rollout_steps.rollout_plan_id
            AND earlier.sequence < rollout_steps.sequence AND earlier.state = 'pending'
        )
      SQL
  }

  STATES.each { |name| define_method(:"#{name}?") { state == name } }

  def manual? = scheduled_at.nil?
end
