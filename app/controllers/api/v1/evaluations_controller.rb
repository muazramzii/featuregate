module Api
  module V1
    class EvaluationsController < BaseController
      MAX_BATCH = 100

      before_action { require_scope("evaluate") }

      def create
        flag_key = require_string(body, "flag_key")
        results = evaluate([ Evaluation::Service::Request.new(flag_key: flag_key, default: body["default"]) ])
        render json: results.first.as_json.except(:flag_key)
      end

      def batch
        flags = body["flags"]
        unless flags.is_a?(Array) && flags.size.between?(1, MAX_BATCH) && flags.all?(Hash)
          raise ApiError.new("invalid_request", "flags must be a list of 1 to #{MAX_BATCH} objects.", :unprocessable_content)
        end

        requests = flags.map { |flag| Evaluation::Service::Request.new(flag_key: require_string(flag, "flag_key"), default: flag["default"]) }
        render json: { results: evaluate(requests) }
      end

      private

      def evaluate(requests)
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC, :float_millisecond)
        context = Evaluation::Context.parse(body.fetch("context", {}))
        results = Evaluation::Service.new(api_key.environment).call(requests, context)
        Evaluation::Recorder.record(results, latency_ms: Process.clock_gettime(Process::CLOCK_MONOTONIC, :float_millisecond) - started)
        results
      end
    end
  end
end
