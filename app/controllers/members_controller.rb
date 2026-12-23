class MembersController < WorkspaceController
  before_action :load_member, only: %i[update destroy]

  def index
    authorize current_organization, :show?
    @members = current_organization.memberships.includes(:user).sort_by { |member| [ Permissions::ROLES.index(member.role), member.user.name.downcase ] }
    @invitations = current_organization.invitations.open.includes(:inviter).order(created_at: :desc)
    @invite_url = flash[:invite_url]
  end

  def update
    authorize @member
    Workspaces::Members.new(current_membership).change_role!(@member, params.expect(membership: [ :role ])[:role])
    redirect_to members_path, notice: "#{@member.user.name} is now #{Permissions.label(@member.role)}."
  end

  def destroy
    authorize @member
    Workspaces::Members.new(current_membership).remove!(@member)
    leaving = @member.user_id == current_user.id
    redirect_to leaving ? root_path : members_path, notice: leaving ? "You left #{current_organization.name}." : "#{@member.user.name} removed.", status: :see_other
  end

  private

  def load_member
    @member = current_organization.memberships.find(params[:id])
  end
end
