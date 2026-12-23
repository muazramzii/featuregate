class RolloutPlanPolicy < ApplicationPolicy
  def review? = can?(:review_production) && record.created_by_id != user.id

  def advance?
    return can?(:review_production) if production?

    FlagConfigPolicy.new(membership, record.flag_config).plan_rollout?
  end

  def resume? = advance?

  def cancel? = advance? || (record.created_by_id == user.id && can?(:propose_production))

  private

  def production? = record.environment.production?
end
