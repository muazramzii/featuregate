# Base for pages that belong to one project and environment. Every lookup starts
# from the workspace, so keys only resolve inside it.
class ProjectController < WorkspaceController
  before_action :load_project

  private

  def load_project
    @current_project = current_organization.projects.find_by!(key: params[:project_key])
    @current_environment = current_project.environments.find_by!(key: params[:env_key])
    session[:project_id] = current_project.id
    session[:environment_id] = current_environment.id
  end
end
