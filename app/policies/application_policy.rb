# Policies receive a Membership rather than a User: a role only means something
# inside one workspace. Every check also requires the record to belong to that
# workspace, so a leaked or guessed id is refused even if a query was unscoped.
class ApplicationPolicy
  attr_reader :membership, :record

  def initialize(membership, record)
    raise Pundit::NotAuthorizedError, "a workspace membership is required" unless membership.is_a?(Membership)

    @membership = membership
    @record = record
  end

  def index? = can?(:view)

  def show? = can?(:view)

  private

  def can?(capability) = same_workspace? && membership.can?(capability)

  def same_workspace? = record.organization_id == membership.organization_id

  def user = membership.user
end
