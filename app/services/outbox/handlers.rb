module Outbox
  # Handlers must be idempotent: delivery is at least once.
  module Handlers
    module_function

    def call(event)
      case event.event_type
      when "flag_config.changed" then config_changed(event)
      when "rollout_plan.stopped" then rollout_stopped(event)
      else raise ArgumentError, "no handler for #{event.event_type}"
      end
    end

    # Drops cached statistics and tells open dashboards to refresh themselves.
    # Evaluation needs neither: it reads the current version from the database.
    def config_changed(event)
      config = FlagConfig.find(event.aggregate_id)
      Analytics::Summary.expire(config.environment_id)
      Turbo::StreamsChannel.broadcast_refresh_to(config)
      Turbo::StreamsChannel.broadcast_refresh_to(config.environment)
    end

    # Tells the people who planned and approved the rollout, if they are still in
    # the workspace.
    def rollout_stopped(event)
      plan = RolloutPlan.find(event.aggregate_id)
      Turbo::StreamsChannel.broadcast_refresh_to(plan.flag_config)
      Turbo::StreamsChannel.broadcast_refresh_to(plan.environment)
      return unless plan.paused? || plan.reverted? # someone was faster

      plan.organization.users.where(id: [ plan.created_by_id, plan.reviewer_id ]).find_each { |user| RolloutMailer.stopped(plan, user).deliver_later }
    end
  end
end
