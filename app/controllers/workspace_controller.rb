# Base for every page inside a workspace. The membership lookup is the tenant
# boundary: a slug the user does not belong to is indistinguishable from one
# that does not exist.
class WorkspaceController < ApplicationController
  include Pundit::Authorization

  before_action :authenticate_user!
  before_action :load_membership
  after_action :verify_authorized

  rescue_from DomainError::InvalidState, DomainError::Invalid, with: :redirect_with_problem

  helper_method :current_membership, :current_organization, :current_project, :current_environment, :nav_project, :nav_environment, :memberships

  def default_url_options
    return {} if @current_membership.nil?

    { org_slug: current_organization.slug, project_key: nav_project&.key, env_key: nav_environment&.key }.compact
  end

  private

  attr_reader :current_membership, :current_project, :current_environment

  def pundit_user = current_membership

  def load_membership
    @current_membership = current_user.memberships.joins(:organization).includes(:organization)
      .find_by!(organizations: { slug: params[:org_slug] })
    session[:organization_id] = current_organization.id
  end

  def current_organization = current_membership.organization

  def memberships
    @memberships ||= current_user.memberships.includes(:organization).sort_by { |membership| membership.organization.name.downcase }
  end

  # Workspace-level pages still need somewhere for the sidebar links to point:
  # the project used last, or the first one that is not archived.
  def nav_project
    @nav_project ||= current_project || begin
      projects = current_organization.projects.active.order(:name)
      projects.find_by(id: session[:project_id]) || projects.first
    end
  end

  def nav_environment
    @nav_environment ||= current_environment || begin
      environments = nav_project&.environments.to_a
      environments.find { |environment| environment.id == session[:environment_id] } || environments.first
    end
  end

  def redirect_with_problem(error)
    redirect_back_or_to workspace_path, alert: error.message, status: :see_other
  end

  def page_number = [ params[:page].to_s.to_i, 1 ].max
end
