# Finds rollout steps whose time has come and hands each one to its own job.
class RolloutScheduleJob < ApplicationJob
  queue_as :critical

  def perform
    RolloutStep.due.pluck(:id).each { |id| ApplyRolloutStepJob.perform_later(id) }
  end
end
