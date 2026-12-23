module Api
  module V1
    class OutcomesController < BaseController
      before_action { require_scope("events") }

      def create
        entries, report_id = body.values_at("outcomes", "report_id")
        unless Analytics::Outcomes.valid_report_id?(report_id)
          raise ApiError.new("invalid_request", "report_id must be 8 to 64 letters, digits, hyphens or underscores.", :unprocessable_content)
        end
        unless entries.is_a?(Array) && entries.size.between?(1, Analytics::Outcomes::MAX_ENTRIES)
          raise ApiError.new("invalid_request", "outcomes must be a list of 1 to #{Analytics::Outcomes::MAX_ENTRIES} objects.", :unprocessable_content)
        end

        render json: Analytics::Outcomes.new(api_key.environment).ingest(report_id: report_id, entries: entries).to_h, status: :accepted
      end
    end
  end
end
