class RolloutPlansController < ReleaseRecordController
  before_action :load_plan, except: %i[new create]
  before_action :load_config, only: %i[new create]

  Row = Data.define(:percent, :time)
  DEFAULT_ROWS = %w[10 50 100].map { |percent| Row.new(percent: percent, time: "") }.freeze
  # The brake fields as they were typed.
  BrakeForm = Data.define(:enabled, :max_increase, :min_outcomes, :action)

  def new
    authorize @config, :plan_rollout?
    @rows = DEFAULT_ROWS
    @variation = @config.snapshot["variations"].first["key"]
    @base_version_id = @config.current_version_id
    # Useless without results from the app, so it is on only where there are some.
    @brake = BrakeForm.new(enabled: reports_results?, max_increase: "2", min_outcomes: "100", action: "hold")
  end

  def create
    authorize @config, :plan_rollout?
    @rows = submitted_rows
    @variation = params[:variation].to_s
    @reason = params[:reason].to_s
    @base_version_id = params[:base_version_id].to_s.to_i
    @brake = submitted_brake
    plan = Releases::RolloutWorkflow.create!(config: @config, membership: current_membership, base_version_id: @base_version_id,
      variation: @variation, steps: @rows.map { |row| step_input(row) }, reason: @reason, brake: brake_settings)
    redirect_to rollout_plan_path(plan), notice: plan.active? ? "Rollout started. Steps run at their scheduled time, or when you run them." : "Rollout submitted for review. Someone else has to approve it."
  rescue DomainError::Invalid => error
    show_problems(error.messages)
  rescue ActiveRecord::RecordInvalid => error
    show_problems(error.record.errors.full_messages)
  end

  def show
    authorize @plan
    @config = @plan.flag_config
    @reading = @plan.brake_reading
    @events = current_organization.audit_events.where(resource_type: "RolloutPlan", resource_id: @plan.id).includes(:actor).order(:created_at, :id)
  end

  def approve
    authorize @plan, :review?
    workflow.approve!
    done "Approved. Steps can now run."
  end

  def reject
    authorize @plan, :review?
    workflow.reject!(note: params[:note].to_s)
    done "Rollout rejected."
  end

  def cancel
    authorize @plan
    workflow.cancel!
    done "Rollout cancelled. The flag keeps the percentage it had reached."
  end

  def advance
    authorize @plan
    workflow.advance!(step_id: params[:step_id].to_s.to_i)
    @plan.reload
    if @plan.paused? || @plan.reverted?
      redirect_to rollout_plan_path(@plan), alert: "The step did not run. The brake stopped the rollout instead: #{@plan.stop_reason}."
    elsif @plan.stale?
      redirect_to rollout_plan_path(@plan), alert: "The step did not run because the flag changed outside this plan. The plan is closed."
    else
      done @plan.completed? ? "Final step applied. The rollout is complete." : "Step applied."
    end
  end

  def resume
    authorize @plan
    workflow.resume!(reason: params[:reason].to_s)
    done "The rollout continues. The brake counts results from now on."
  end

  private

  def reports_results? = @config.outcome_buckets.exists?(bucket_start: 7.days.ago..)

  helper_method :reports_results?

  def submitted_brake
    fields = params.permit(brake: BrakeForm.members)[:brake].to_h
    BrakeForm.new(enabled: fields["enabled"] == "true", **%i[max_increase min_outcomes action].index_with { |name| fields[name.to_s].to_s })
  end

  def brake_settings
    return unless @brake.enabled

    Releases::Brake::Settings.new(action: @brake.action, max_increase: Snapshots::Weights.basis_points(@brake.max_increase),
      min_outcomes: Integer(@brake.min_outcomes, 10, exception: false))
  end

  def load_plan
    @plan = find_in_environment(RolloutPlan)
  end

  def load_config
    @flag = current_project.feature_flags.includes(:flag_variations).find_by!(key: params[:flag])
    @config = @flag.config_for(current_environment)
  end

  def submitted_rows
    rows = params.permit(steps: {})[:steps].to_h.values.grep(Hash)
    rows.first(RolloutPlan::MAX_STEPS + 1).map { |row| Row.new(percent: row[:percent].to_s, time: row[:time].to_s) }
  end

  def step_input(row)
    Releases::RolloutWorkflow::StepInput.new(basis_points: Snapshots::Weights.basis_points(row.percent), scheduled_at: utc_time(row.time))
  end

  # datetime-local has no zone. The form says UTC, so it is read as UTC.
  def utc_time(text)
    return if text.blank?

    Time.utc(*DateTime.strptime(text, "%Y-%m-%dT%H:%M").then { |time| [ time.year, time.month, time.day, time.hour, time.minute ] })
  rescue Date::Error
    raise DomainError::Invalid, "\"#{text.first(30)}\" is not a date and time."
  end

  def workflow = Releases::RolloutWorkflow.new(@plan, current_membership)

  def done(message) = redirect_to(rollout_plan_path(@plan), notice: message)

  def show_problems(problems)
    @problems = problems
    render :new, status: :unprocessable_content
  end
end
