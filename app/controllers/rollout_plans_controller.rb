class RolloutPlansController < ReleaseRecordController
  before_action :load_plan, except: %i[new create]
  before_action :load_config, only: %i[new create]

  Row = Data.define(:percent, :time)
  DEFAULT_ROWS = %w[10 50 100].map { |percent| Row.new(percent: percent, time: "") }.freeze

  def new
    authorize @config, :plan_rollout?
    @rows = DEFAULT_ROWS
    @variation = @config.snapshot["variations"].first["key"]
    @base_version_id = @config.current_version_id
  end

  def create
    authorize @config, :plan_rollout?
    @rows = submitted_rows
    @variation = params[:variation].to_s
    @reason = params[:reason].to_s
    @base_version_id = params[:base_version_id].to_i
    plan = Releases::RolloutWorkflow.create!(config: @config, membership: current_membership, base_version_id: @base_version_id,
      variation: @variation, steps: @rows.map { |row| step_input(row) }, reason: @reason)
    redirect_to rollout_plan_path(plan), notice: plan.active? ? "Rollout started. Steps run at their scheduled time, or when you run them." : "Rollout submitted for review. Someone else has to approve it."
  rescue DomainError::Invalid => error
    show_problems(error.messages)
  rescue ActiveRecord::RecordInvalid => error
    show_problems(error.record.errors.full_messages)
  end

  def show
    authorize @plan
    @config = @plan.flag_config
    @events = current_organization.audit_events.where(resource_type: "RolloutPlan", resource_id: @plan.id).includes(:actor).order(:created_at, :id)
  end

  def approve
    authorize @plan, :review?
    workflow.approve!
    done "Approved. Steps can now run."
  end

  def reject
    authorize @plan, :review?
    workflow.reject!(note: params[:note])
    done "Rollout rejected."
  end

  def cancel
    authorize @plan
    workflow.cancel!
    done "Rollout cancelled. The flag keeps the percentage it had reached."
  end

  def advance
    authorize @plan
    workflow.advance!(step_id: params[:step_id].to_i)
    @plan.reload
    if @plan.stale?
      redirect_to rollout_plan_path(@plan), alert: "The step did not run because the flag changed outside this plan. The plan is closed."
    else
      done @plan.completed? ? "Final step applied. The rollout is complete." : "Step applied."
    end
  end

  private

  def load_plan
    @plan = find_in_environment(RolloutPlan)
  end

  def load_config
    @flag = current_project.feature_flags.includes(:flag_variations).find_by!(key: params[:flag])
    @config = @flag.config_for(current_environment)
  end

  def submitted_rows
    rows = params.permit(steps: {}).fetch(:steps, {}).to_h.values.grep(Hash)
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
