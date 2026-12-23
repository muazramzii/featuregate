class SegmentsController < ProjectController
  before_action :load_segment, except: %i[index new create]

  def index
    authorize current_project, :show?
    @archived = params[:archived] == "true"
    scope = @archived ? current_project.segments.where.not(archived_at: nil) : current_project.segments.active
    @query = params[:q].to_s.strip.first(100)
    scope = scope.where("key ILIKE :q OR name ILIKE :q", q: "%#{Segment.sanitize_sql_like(@query)}%") if @query.present?
    @page = Page.new(scope.includes(:segment_versions).order(:key), number: page_number)
  end

  def new
    @segment = current_project.segments.new
    authorize @segment, :create?
    @conditions = []
  end

  def create
    @segment = current_project.segments.new(params.expect(segment: %i[key name description]))
    authorize @segment
    @conditions = parsed_conditions
    segment = Workspaces::Segments.new(current_membership).create!(project: current_project,
      attributes: @segment.attributes.slice("key", "name", "description"), conditions: @conditions)
    redirect_to segment_path(key: segment.key), notice: "Segment created."
  rescue ActiveRecord::RecordInvalid => error
    show_problems(:new, error.record.errors.full_messages)
  rescue DomainError::Invalid => error
    show_problems(:new, error.messages)
  end

  def show
    authorize @segment
    @versions = @segment.segment_versions.includes(:created_by).order(version_number: :desc)
    @configs = @segment.using_configs.includes(:feature_flag, :environment, :current_version).order(:feature_flag_id, :environment_id)
  end

  def edit
    authorize @segment, :update?
    @conditions = @segment.latest_version.conditions
    @base_version = @segment.latest_version.version_number
  end

  def update
    authorize @segment
    @base_version = params[:base_version].to_i
    @conditions = parsed_conditions
    Workspaces::Segments.new(current_membership).revise!(@segment, attributes: params.expect(segment: %i[name description]),
      conditions: @conditions, base_version: @base_version)
    redirect_to segment_path(key: @segment.key), notice: "Segment saved. Flags keep the version they were set up with until you update them."
  rescue ActiveRecord::RecordInvalid
    show_problems(:edit, @segment.errors.full_messages)
  rescue DomainError::Invalid => error
    show_problems(:edit, error.messages)
  end

  def archive
    authorize @segment
    Workspaces::Segments.new(current_membership).archive!(@segment)
    redirect_to segments_path, notice: "#{@segment.name} archived."
  end

  private

  def load_segment
    @segment = current_project.segments.includes(:segment_versions).find_by!(key: params[:key])
  end

  def parsed_conditions
    problems = []
    rows = params.permit(conditions: {}).fetch(:conditions, {}).to_h
    conditions = Flags::ConditionParams.new(rows, project: current_project, label: "Segment", errors: problems).to_a
    raise DomainError::Invalid, problems if problems.any?

    conditions
  end

  def show_problems(template, problems)
    @problems = problems
    render template, status: :unprocessable_content
  end
end
