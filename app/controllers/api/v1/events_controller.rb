module Api
  module V1
    class EventsController < BaseController
      before_action { require_scope("events") }

      def create
        events = body["events"]
        unless events.is_a?(Array) && events.size.between?(1, Analytics::Telemetry::MAX_EVENTS)
          raise ApiError.new("invalid_request", "events must be a list of 1 to #{Analytics::Telemetry::MAX_EVENTS} objects.", :unprocessable_content)
        end

        outcome = Analytics::Telemetry.new(api_key.environment).ingest(events)
        render json: outcome.to_h, status: :accepted
      end
    end
  end
end
