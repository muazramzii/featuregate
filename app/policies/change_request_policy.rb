class ChangeRequestPolicy < ApplicationPolicy
  # Whoever asked for a production change can never be the one who approves it.
  # A database check constraint holds the same line.
  def review? = can?(:review_production) && !requester?

  def apply? = can?(:review_production)

  def submit? = requester? && can?(:propose_production)

  def cancel? = (requester? && can?(:propose_production)) || can?(:review_production)

  private

  def requester? = record.requester_id == user.id
end
