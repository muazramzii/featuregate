# Hands every rollout with a brake, and every step whose time has come, to a job
# of its own.
class RolloutScheduleJob < ApplicationJob
  queue_as :critical

  def perform
    RolloutPlan.watched.pluck(:id).each { |id| CheckRolloutBrakeJob.perform_later(id) }
    RolloutStep.due.pluck(:id).each { |id| ApplyRolloutStepJob.perform_later(id) }
  end
end
