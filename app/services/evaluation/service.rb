module Evaluation
  # Evaluates flags for one environment. The environment comes from the
  # authenticated credential, never from request parameters, so a flag key can
  # only ever resolve inside the caller's own project.
  #
  # The current version is read from PostgreSQL on every call. That is what lets
  # a kill switch take effect on the next request without any invalidation.
  class Service
    Request = Data.define(:flag_key, :default)
    Result = Data.define(:flag_key, :value, :variation_key, :reason, :version, :config_id) do
      def error? = %w[ERROR INVALID_CONTEXT].include?(reason)

      def as_json(*) = { flag_key: flag_key, value: value, variation_key: variation_key, reason: reason, version: version }
    end

    def initialize(environment)
      @environment = environment
      @project = environment.project
    end

    def call(requests, context)
      configs = load_configs(requests.map(&:flag_key))
      segments = Snapshots.pinned_segments(configs.values.map(&:snapshot))
      requests.map { |request| evaluate(request, configs[request.flag_key], segments, context) }
    end

    private

    def load_configs(keys)
      return {} if @project.archived?

      FlagConfig.joins(:feature_flag).includes(:feature_flag, :current_version)
        .where(environment_id: @environment.id, feature_flags: { key: keys })
        .index_by { |config| config.feature_flag.key }
    end

    def evaluate(request, config, segments, context)
      return fallback(request, "FLAG_NOT_FOUND") if config&.current_version.nil?

      decision = Evaluator.new(
        snapshot: config.snapshot, segments: segments, project_id: @project.id,
        flag_key: config.feature_flag.key, environment_key: @environment.key
      ).call(context, archived: config.feature_flag.archived?)
      Result.new(flag_key: request.flag_key, value: decision.value, variation_key: decision.variation_key,
        reason: decision.reason, version: config.current_version.version_number, config_id: config.id)
    rescue StandardError => error
      Rails.error.report(error, handled: true, context: { flag_config_id: config&.id })
      fallback(request, "ERROR", config: config)
    end

    def fallback(request, reason, config: nil)
      Result.new(flag_key: request.flag_key, value: request.default, variation_key: nil, reason: reason,
        version: config&.current_version&.version_number, config_id: config&.id)
    end
  end
end
