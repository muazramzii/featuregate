module Releases
  # Tells whether the variation being rolled out fails more often than the one it
  # replaces. The numbers are what the application reported about itself:
  # FeatureGate compares them but can't see what the application counts as a
  # failure. This class only reads. RolloutWorkflow acts on the answer.
  class Brake
    ACTIONS = %w[hold revert].freeze
    MAX_INCREASE = (1..5_000)
    MIN_OUTCOMES = (20..100_000)
    # A failure that starts days into a step would drown in the good results
    # before it, so recent results are also compared on their own.
    RECENT = 30.minutes
    # How many standard errors apart the two rates must be. 3 would do for a
    # single comparison. This one is repeated every 30 seconds, and with 3 chance
    # alone stops up to half of all healthy rollouts within a day.
    # script/brake_simulation.rb measures it.
    MIN_DISTANCE = 5.0

    Settings = Data.define(:action, :max_increase, :min_outcomes) do
      def problems
        [ ("Choose what the brake does when it stops the rollout." unless ACTIONS.include?(action)),
          ("The brake needs a difference between 0.01 and 50 percentage points, with at most two decimals." unless max_increase && MAX_INCREASE.cover?(max_increase)),
          ("The brake needs between 20 and 100,000 results from each variation." unless min_outcomes && MIN_OUTCOMES.cover?(min_outcomes)) ].compact
      end
    end

    Group = Data.define(:key, :ok, :errors) do
      def total = ok + errors
      def error_rate = total.zero? ? 0.0 : errors.fdiv(total)
    end

    Comparison = Data.define(:target, :rest) do
      def smallest = [ target.total, rest.total ].min
      def increase = target.error_rate - rest.error_rate

      def worse?(max_increase:, min_outcomes:)
        smallest >= min_outcomes && increase * Snapshots::Weights::TOTAL > max_increase && distance >= MIN_DISTANCE
      end

      # Two-proportion z-score with a pooled rate and a continuity correction,
      # which matters when there are only a few failures.
      def distance
        spread = 1.fdiv(target.total) + 1.fdiv(rest.total)
        pooled = (target.errors + rest.errors).fdiv(target.total + rest.total)
        variance = pooled * (1 - pooled) * spread
        variance.positive? ? (increase - (spread / 2)) / Math.sqrt(variance) : 0.0
      end
    end

    # status is :worse, :clear, or :waiting while there are too few results.
    Reading = Data.define(:status, :comparison, :since) do
      %i[worse clear waiting].each { |name| define_method(:"#{name}?") { status == name } }

      def sentence
        [ comparison.target, comparison.rest ].map { |group| "#{group.key} failed in #{(group.error_rate * 100).round(1)}% of #{ActiveSupport::NumberHelper.number_to_delimited(group.total)} results" }.join(", ")
      end

      def evidence
        { "since" => since.iso8601, "groups" => [ comparison.target, comparison.rest ].map { |group| group.to_h.transform_keys(&:to_s) } }
      end
    end

    def self.reading_from(evidence)
      return if evidence.blank?

      groups = evidence.fetch("groups").map { |group| Group.new(**group.symbolize_keys) }
      Reading.new(status: :worse, comparison: Comparison.new(*groups), since: Time.iso8601(evidence.fetch("since")))
    end

    def initialize(plan)
      @plan = plan
    end

    # nil until a step has run: before that there is nothing to compare.
    def read(now: Time.current)
      return if since.nil?

      recent_start = [ since, now - RECENT ].max
      whole, recent = compare(recent_start)
      worse = [ recent, whole ].find { |comparison| comparison.worse?(max_increase: @plan.brake_max_increase, min_outcomes: @plan.brake_min_outcomes) }
      return Reading.new(status: :worse, comparison: worse, since: worse.equal?(recent) ? recent_start : since) if worse

      Reading.new(status: whole.smallest >= @plan.brake_min_outcomes ? :clear : :waiting, comparison: whole, since: since)
    end

    private

    # Counts are kept per minute, so a step is judged from the next full minute.
    def since
      @since ||= [ @plan.last_applied_step&.applied_at, @plan.resumed_at ].compact.max&.then { |time| time.utc.beginning_of_minute + 1.minute }
    end

    def compare(recent_start)
      keys = [ @plan.target_variation, @plan.resting_variation ]
      recent = OutcomeBucket.sanitize_sql([ "FILTER (WHERE bucket_start >= ?)", recent_start ])
      sums = OutcomeBucket.where(flag_config_id: @plan.flag_config_id, variant_key: keys, bucket_start: since..).group(:variant_key)
        .pluck(:variant_key, *[ "SUM(ok_count)", "SUM(error_count)", "SUM(ok_count) #{recent}", "SUM(error_count) #{recent}" ].map { |sql| Arel.sql(sql) })
        .to_h { |key, *counts| [ key, counts.map(&:to_i) ] }
      [ 0, 2 ].map do |offset|
        Comparison.new(*keys.map { |key| Group.new(key, *sums.fetch(key, [ 0, 0, 0, 0 ])[offset, 2]) })
      end
    end
  end
end
