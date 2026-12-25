class OnboardingsController < ApplicationController
  layout "auth"
  before_action :authenticate_user!
  before_action :refuse_shared_account

  def new
    @form = { name: "", project_name: "" }
  end

  def create
    @form = params.expect(onboarding: %i[name project_name]).to_h.symbolize_keys
    organization = Workspaces::Create.call(user: current_user, name: @form[:name], project_name: @form[:project_name])
    redirect_to workspace_path(org_slug: organization.slug), notice: "Workspace created with development, staging and production environments."
  rescue ActiveRecord::RecordInvalid => error
    @errors = error.record.errors.full_messages.map { |message| "#{error.record.model_name.human}: #{message}" }
    render :new, status: :unprocessable_content
  end

  private

  # A workspace made with a shared account would show up for every other visitor.
  def refuse_shared_account
    redirect_to root_path, alert: "This demo account is shared. Create an account of your own to get your own workspace." if Demo.shared?(current_user)
  end
end
