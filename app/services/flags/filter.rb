module Flags
  # Turns the flag list's query string into a scope. Unknown values are ignored.
  class Filter
    LIFECYCLES = %w[live active permanent deprecated stale archived].freeze
    STATES = %w[on off].freeze

    attr_reader :query, :lifecycle, :state, :value_type, :tag

    def initialize(params, environment:, stale_after_days:)
      @query = params[:q].to_s.strip.first(100)
      @lifecycle = LIFECYCLES.include?(params[:lifecycle]) ? params[:lifecycle] : "live"
      @state = params[:state] if STATES.include?(params[:state])
      @value_type = params[:type] if FeatureFlag::VALUE_TYPES.include?(params[:type])
      @tag = params[:tag].to_s.strip.downcase.first(32).presence
      @environment = environment
      @stale_after_days = stale_after_days
    end

    def active? = query.present? || lifecycle != "live" || state || value_type || tag

    def apply(scope)
      scope = scope.search(query) if query.present?
      scope = by_lifecycle(scope)
      scope = scope.where(value_type: value_type) if value_type
      scope = scope.where("? = ANY(feature_flags.tags)", tag) if tag
      scope = scope.where(id: FlagConfig.where(environment_id: @environment.id, enabled: state == "on").select(:feature_flag_id)) if state
      scope
    end

    private

    def by_lifecycle(scope)
      case lifecycle
      when "live" then scope.live
      when "stale" then scope.stale(@stale_after_days)
      else scope.where(lifecycle: lifecycle)
      end
    end
  end
end
