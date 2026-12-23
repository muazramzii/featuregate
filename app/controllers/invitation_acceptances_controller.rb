class InvitationAcceptancesController < ApplicationController
  layout "auth"

  def show
    @invitation = Invitation.includes(:organization, :inviter).find_by_token(params[:token])
    # Come back here after signing in or signing up.
    store_location_for(:user, invitation_acceptance_path(token: params[:token])) if @invitation&.usable? && !user_signed_in?
    render :show, status: @invitation&.usable? ? :ok : :not_found
  end

  def create
    authenticate_user!
    membership = Workspaces::Members.accept!(token: params[:token], user: current_user)
    redirect_to workspace_path(org_slug: membership.organization.slug), notice: "You joined #{membership.organization.name}."
  rescue DomainError::InvalidState => error
    redirect_to root_path, alert: error.message
  end
end
