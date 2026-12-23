class FeatureFlagPolicy < ApplicationPolicy
  def create? = can?(:manage_flags)

  def update? = can?(:manage_flags)

  def archive? = can?(:manage_flags)
end
