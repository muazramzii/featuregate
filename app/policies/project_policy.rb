class ProjectPolicy < ApplicationPolicy
  def create? = can?(:manage_projects)

  def update? = can?(:manage_projects)

  def archive? = can?(:manage_projects)
end
