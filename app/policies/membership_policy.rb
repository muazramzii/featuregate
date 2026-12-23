class MembershipPolicy < ApplicationPolicy
  # Only owners may touch an owner's membership.
  def update? = can?(:manage_members) && (!record.owner? || membership.owner?)

  def destroy? = update?
end
