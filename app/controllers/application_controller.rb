class ApplicationController < ActionController::Base
  allow_browser versions: :modern
  stale_when_importmap_changes

  before_action { Current.request_id = request.request_id }
  before_action { Current.user = current_user }
  before_action :no_store

  rescue_from ActiveRecord::RecordNotFound, with: :render_not_found
  rescue_from Pundit::NotAuthorizedError, with: :render_forbidden
  rescue_from DomainError::StaleVersion, with: :render_conflict

  helper_method :theme

  private

  # Signed-in pages must not reappear from a shared machine's cache.
  def no_store
    response.headers["Cache-Control"] = "no-store" if user_signed_in?
  end

  def theme = current_user&.theme || "system"

  def render_not_found
    render_problem(:not_found, "Page not found", "It may have been moved or archived, or you may not have access to it.")
  end

  def render_forbidden
    render_problem(:forbidden, "You don't have permission to do that", "Ask a workspace owner or admin if you need this for your work.")
  end

  def render_conflict(error)
    render_problem(:conflict, "This changed while you were working", error.message)
  end

  def render_problem(status, title, message)
    @problem = { title: title, message: message }
    respond_to do |format|
      format.html { render "shared/problem", status: status, layout: "problem" }
      format.any { head status }
    end
  end

  def after_sign_in_path_for(resource)
    stored_location_for(resource) || root_path
  end

  def after_sign_out_path_for(_scope) = new_user_session_path
end
