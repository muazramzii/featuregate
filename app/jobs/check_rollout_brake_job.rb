# Compares the results of one rollout and stops it if it has become worse.
class CheckRolloutBrakeJob < ApplicationJob
  queue_as :critical

  def perform(plan_id)
    plan = RolloutPlan.find_by(id: plan_id)
    return if plan.nil?

    outcome = Releases::RolloutWorkflow.new(plan).check_brake!
    # Keeps the numbers on an open rollout page current.
    Turbo::StreamsChannel.broadcast_refresh_to(plan) if %i[clear waiting].include?(outcome) && new_results?(plan)
  end

  private

  def new_results?(plan) = plan.flag_config.outcome_buckets.exists?(bucket_start: 1.minute.ago.beginning_of_minute..)
end
