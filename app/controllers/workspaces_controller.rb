class WorkspacesController < WorkspaceController
  def show
    authorize current_organization
    flash.keep
    redirect_to nav_project ? overview_path : projects_path
  end
end
