# Sends people to the right place: sign in, create a workspace, or carry on in
# the one they used last.
class HomeController < ApplicationController
  before_action :authenticate_user!

  def show
    membership = current_user.memberships.joins(:organization).includes(:organization)
      .order(Arel.sql("organizations.id = #{session[:organization_id].to_i} DESC"), :id).first
    redirect_to membership ? workspace_path(org_slug: membership.organization.slug) : new_onboarding_path
  end
end
