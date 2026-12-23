class OrganizationPolicy < ApplicationPolicy
  def update? = can?(:manage_workspace)

  def purge_audit? = can?(:manage_workspace)

  private

  def same_workspace? = record.id == membership.organization_id
end
