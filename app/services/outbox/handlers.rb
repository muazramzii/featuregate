module Outbox
  # Handlers must be idempotent: delivery is at least once.
  module Handlers
    module_function

    def call(event)
      case event.event_type
      when "flag_config.changed" then config_changed(event)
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
  end
end
