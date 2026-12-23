# Idempotent: the workflow re-checks state, order, schedule and version under a
# row lock, so duplicate or late deliveries change nothing.
class ApplyRolloutStepJob < ApplicationJob
  queue_as :critical

  def perform(step_id)
    step = RolloutStep.find_by(id: step_id)
    return if step.nil?

    Releases::RolloutWorkflow.new(step.rollout_plan).run_scheduled!(step_id: step.id)
  end
end
