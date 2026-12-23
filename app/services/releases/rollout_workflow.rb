module Releases
  # A plan is an ordered list of percentages for one variation. In production a
  # second person approves the whole plan before any step can run. Steps run on
  # schedule or by hand, one at a time.
  #
  # A plan can have a brake. It never makes a rollout go faster: it stops the
  # rollout when the application reports more failures, and it holds a scheduled
  # step back until there are enough results from the step before it.
  class RolloutWorkflow
    StepInput = Data.define(:basis_points, :scheduled_at)
    # Scheduled steps are picked up every 30 seconds, so a minute late is on time.
    ON_TIME = 1.minute

    def self.create!(config:, membership:, base_version_id:, variation:, steps:, reason:, brake: nil)
      Pundit.authorize(membership, config, :plan_rollout?)
      FlagConfig.transaction do
        config.lock!
        raise DomainError::StaleVersion if config.current_version_id != base_version_id

        check_can_start!(config, variation, steps, brake)
        rest = resting_variation(config.snapshot, variation)
        plan = config.rollout_plans.create!(expected_version_id: base_version_id, created_by: membership.user, reason: reason.to_s.strip,
          state: config.production? ? "pending_approval" : "active", target_variation: variation,
          brake_action: brake&.action, brake_max_increase: brake&.max_increase, brake_min_outcomes: brake&.min_outcomes)
        steps.each.with_index(1) do |step, sequence|
          plan.rollout_steps.create!(sequence: sequence, scheduled_at: step.scheduled_at,
            weights: Snapshots::Weights.split(target: variation, rest: rest, basis_points: step.basis_points))
        end
        audit(plan, "rollout_plan.#{plan.active? ? 'started' : 'submitted'}", actor: membership.user, reason: plan.reason)
        plan
      end
    end

    # What everyone outside the rollout keeps getting.
    def self.resting_variation(snapshot, target)
      [ snapshot["default_variation"], snapshot["off_variation"], *snapshot["variations"].pluck("key") ].find { |key| key != target }
    end

    def self.check_can_start!(config, variation, steps, brake)
      problems = []
      problems << "Turn the flag on before planning a rollout." unless config.enabled?
      problems << "Finish or cancel the open rollout plan first." if config.open_rollout_plan
      problems << "Choose an existing variation to roll out." unless config.snapshot["variations"].pluck("key").include?(variation)
      problems << "This flag has only one variation, so there is nothing to roll out." if config.snapshot["variations"].one?
      problems.concat(step_problems(steps))
      problems.concat(brake.problems) if brake
      problems << "Step 1 is what the flag serves already. Start with a larger percentage." if problems.empty? && changes_nothing?(config, variation, steps.first)
      raise DomainError::Invalid, problems if problems.any?
    end

    # Happens after a rollout was stopped half-way and a new one starts from there.
    def self.changes_nothing?(config, variation, step)
      weights = Snapshots::Weights.split(target: variation, rest: resting_variation(config.snapshot, variation), basis_points: step.basis_points)
      config.snapshot["default_weights"] == weights
    end

    def self.step_problems(steps)
      return [ "Add between 1 and #{RolloutPlan::MAX_STEPS} steps." ] unless steps.size.between?(1, RolloutPlan::MAX_STEPS)

      problems = []
      points = steps.map(&:basis_points)
      times = steps.filter_map(&:scheduled_at)
      problems << "Each step needs a percentage above 0 and up to 100, with at most two decimals." unless points.all? { |value| value&.between?(1, 10_000) }
      problems << "Each step must be larger than the one before it." if points.all? && points.each_cons(2).any? { |a, b| b <= a }
      problems << "Scheduled times must be in order." if times.each_cons(2).any? { |a, b| b <= a }
      problems << "Scheduled times must be in the future." if times.any?(&:past?)
      problems
    end

    # Ends a plan and every step that has not run. Used by cancel, reject, the
    # kill switch and any change that makes the plan out of date.
    def self.close!(plan, state:, note:, actor:)
      plan.rollout_steps.where(state: "pending").update_all(state: "cancelled", updated_at: Time.current)
      plan.update!(state: state, stop_reason: note.to_s.truncate(255), cancelled_at: Time.current)
      audit(plan, "rollout_plan.#{state}", actor: actor, reason: note)
    end

    def self.audit(plan, action, actor:, reason:)
      config = plan.flag_config
      keys = Snapshots::Describer.variation_keys(config.snapshot)
      steps = plan.rollout_steps.reload.map { |step| "#{step.sequence}: #{Snapshots::Describer.weights(step.weights, keys: keys)} (#{step.state})" }
      Audit.record!(organization: config.organization, actor: actor, action: action, resource: plan, reason: reason, project: config.project,
        environment: config.environment, label: "#{config.feature_flag.key} (#{config.environment.key})",
        after: { "state" => plan.state, "steps" => steps, "brake" => brake_summary(plan) }.compact)
    end

    def self.brake_summary(plan)
      return unless plan.brake?

      "#{plan.brake_action} at +#{Snapshots::Weights.percent(plan.brake_max_increase)} points after #{plan.brake_min_outcomes} results each"
    end

    def initialize(plan, membership = nil)
      @plan = plan
      @membership = membership
    end

    def approve!
      locked(:review?) do
        require_state!("pending_approval")
        @plan.update!(state: "active", reviewer: @membership.user, reviewed_at: Time.current)
        self.class.audit(@plan, "rollout_plan.approved", actor: @membership.user, reason: "")
      end
    end

    def reject!(note:)
      raise DomainError::Invalid, "Say why you are rejecting this plan." if note.blank?

      locked(:review?) do
        require_state!("pending_approval")
        @plan.update!(reviewer: @membership.user, reviewed_at: Time.current)
        self.class.close!(@plan, state: "rejected", note: note, actor: @membership.user)
      end
    end

    def cancel!(note: "Cancelled by a team member")
      locked(:cancel?) do
        require_state!(*RolloutPlan::OPEN_STATES)
        self.class.close!(@plan, state: "cancelled", note: note, actor: @membership.user)
      end
    end

    # Runs the next step by hand, whether or not it has a scheduled time.
    def advance!(step_id:)
      locked(:advance?) do |config|
        require_state!("active")
        step = @plan.next_step
        raise DomainError::StaleVersion, "That step has already run. Reload to see where the plan is." if step.nil? || step.id != step_id

        apply(step, config, actor: @membership.user)
      end
    end

    # Continues a rollout that the brake stopped. Results from before this moment
    # no longer count, or the brake would stop it again at once.
    def resume!(reason:)
      raise DomainError::Invalid, "Say why it is safe to continue." if reason.blank?

      locked(:resume?) do
        require_state!("paused")
        @plan.update!(state: "active", resumed_at: Time.current, stop_reason: "", brake_evidence: {})
        self.class.audit(@plan, "rollout_plan.resumed", actor: @membership.user, reason: reason.strip)
      end
    end

    # Runs from a background job every 30 seconds while the rollout is going.
    def check_brake!(now: Time.current)
      with_locks do |config|
        next :skipped unless @plan.active? && @plan.brake?

        reading = @plan.brake_reading(now: now)
        next :skipped if reading.nil?

        reading.worse? ? stop(config, reading, actor: nil) : reading.status
      end
    end

    # Runs a scheduled step from a background job. Safe to call any number of
    # times: a step that is no longer due is left alone.
    def run_scheduled!(step_id:, now: Time.current)
      with_locks do |config|
        step = @plan.next_step
        next :skipped unless @plan.active? && step&.id == step_id && step.scheduled_at && step.scheduled_at <= now
        next :waiting if @plan.brake_reading(now: now)&.waiting?

        apply(step, config, actor: nil, now: now)
      end
    end

    private

    def apply(step, config, actor:, now: Time.current)
      return close_outdated(actor) if outdated?(config)

      reading = @plan.brake_reading(now: now)
      return stop(config, reading, actor: actor) if reading&.worse?

      share = Snapshots::Describer.weights(step.weights, keys: Snapshots::Describer.variation_keys(config.snapshot))
      version = Flags::ConfigWriter.new(config).commit(
        expected_version_id: @plan.expected_version_id, kind: "rollout_step", actor: actor,
        reason: "Rollout step #{step.sequence} of #{@plan.rollout_steps.size}: #{share}", except: @plan
      ) { |snapshot| snapshot.merge("default_weights" => step.weights) }

      step.update!(state: "applied", applied_version: version, applied_at: Time.current)
      finished = @plan.rollout_steps.none?(&:pending?)
      @plan.update!(expected_version: version, state: finished ? "completed" : "active", completed_at: finished ? Time.current : nil)
      self.class.audit(@plan, "rollout_plan.completed", actor: actor, reason: "Every step has run") if finished
      keep_gaps(step, now)
      :applied
    end

    # The brake can hold a scheduled step back for hours. The steps after it move
    # by the same time, or they would all follow within minutes.
    def keep_gaps(step, now)
      late = step.scheduled_at ? now - step.scheduled_at : 0
      return unless @plan.brake? && late > ON_TIME

      @plan.rollout_steps.select { |later| later.pending? && later.scheduled_at }.each { |later| later.update!(scheduled_at: later.scheduled_at + late) }
    end

    # actor is the person who tried to run the next step, or nil for the job. The
    # decision to stop is the brake's either way.
    def stop(config, reading, actor:)
      return close_outdated(actor) if outdated?(config)

      note = reading.sentence
      if @plan.brake_action == "revert"
        put_back(config, note)
        self.class.close!(@plan, state: "reverted", note: note, actor: nil)
      else
        @plan.update!(state: "paused", paused_at: Time.current, stop_reason: note)
        self.class.audit(@plan, "rollout_plan.paused", actor: nil, reason: note)
      end
      @plan.update!(brake_evidence: reading.evidence)
      Outbox.publish!(event_type: "rollout_plan.stopped", aggregate_id: @plan.id, dedupe_key: "rollout_plan.stopped:#{@plan.id}:#{SecureRandom.hex(8)}")
      :stopped
    end

    # Serves the default from before the first step again. Rules stay as they are,
    # because a rollout never touches them.
    def put_back(config, note)
      first = @plan.rollout_steps.find(&:applied?).applied_version
      before = config.flag_versions.find_by!(version_number: first.version_number - 1).snapshot.slice("default_variation", "default_weights")
      Flags::ConfigWriter.new(config).commit(expected_version_id: @plan.expected_version_id, kind: "brake", actor: nil, reason: note, except: @plan) do |snapshot|
        snapshot.merge(before)
      end
    end

    def outdated?(config) = config.current_version_id != @plan.expected_version_id || !config.enabled?

    def close_outdated(actor)
      self.class.close!(@plan, state: "stale", note: "The flag changed outside this plan", actor: actor)
      :stale
    end

    def locked(permission)
      Pundit.authorize(@membership, @plan, permission)
      with_locks do |config|
        Pundit.authorize(@membership, @plan, permission)
        yield config
      end
      @plan
    end

    def with_locks
      RolloutPlan.transaction do
        config = @plan.flag_config
        config.lock!
        @plan.lock!
        @plan.rollout_steps.reset
        yield config
      end
    end

    def require_state!(*states)
      return if states.include?(@plan.state)

      raise DomainError::InvalidState, "This plan is already #{@plan.state.humanize.downcase}."
    end
  end
end
