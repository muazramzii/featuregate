class SegmentPolicy < ApplicationPolicy
  def create? = can?(:manage_segments)

  def update? = can?(:manage_segments)

  def archive? = can?(:manage_segments)
end
