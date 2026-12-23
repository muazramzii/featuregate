class InvitationPolicy < ApplicationPolicy
  def create? = can?(:manage_members) && (record.role != "owner" || membership.owner?)

  def destroy? = create?
end
