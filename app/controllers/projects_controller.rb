class ProjectsController < WorkspaceController
  before_action :load_record, except: %i[index new create]

  def index
    authorize current_organization, :show?
    @projects = current_organization.projects.includes(:environments).order(Arel.sql("archived_at IS NOT NULL"), :name)
    @flag_counts = FeatureFlag.live.where(project_id: @projects.map(&:id)).group(:project_id).count
  end

  def new
    @project = current_organization.projects.new
    authorize @project, :create?
  end

  def create
    @project = current_organization.projects.new(params.expect(project: %i[name key description]))
    authorize @project
    project = Workspaces::Create.create_project(membership: current_membership, attributes: @project.attributes.slice("name", "key", "description"))
    redirect_to overview_path(project_key: project.key, env_key: project.environments.first.key), notice: "Project created."
  rescue ActiveRecord::RecordInvalid => error
    @project = error.record if error.record.is_a?(Project)
    render :new, status: :unprocessable_content
  end

  def edit
    authorize @project, :update?
    @environment = @project.environments.new
  end

  def update
    authorize @project
    Workspaces::Projects.new(@project, current_membership).update!(params.expect(project: %i[name description]))
    redirect_to edit_project_path(key: @project.key), notice: "Project saved."
  rescue ActiveRecord::RecordInvalid
    @environment = @project.environments.new
    render :edit, status: :unprocessable_content
  end

  def add_environment
    authorize @project, :update?
    Workspaces::Projects.new(@project, current_membership).add_environment!(params.expect(environment: %i[name key kind]).to_h.symbolize_keys)
    redirect_to edit_project_path(key: @project.key), notice: "Environment added. Every flag starts switched off there."
  rescue ActiveRecord::RecordInvalid => error
    redirect_to edit_project_path(key: @project.key), alert: error.record.errors.full_messages.to_sentence
  end

  def archive
    authorize @project
    Workspaces::Projects.new(@project, current_membership).archive!(confirmation: params[:confirmation].to_s)
    redirect_to projects_path, notice: "#{@project.name} archived. Its API keys now return each caller's fallback value."
  end

  def restore
    authorize @project, :archive?
    Workspaces::Projects.new(@project, current_membership).restore!
    redirect_to projects_path, notice: "#{@project.name} restored."
  end

  private

  def load_record
    @project = current_organization.projects.find_by!(key: params[:key])
  end
end
