class FlagConfigPolicy < ApplicationPolicy
  delegate :kill?, :preview?, to: :environment

  def edit? = environment.edit_directly?

  def propose? = environment.propose?

  # Opens the targeting editor, whichever way the result is saved.
  def change? = edit? || propose?

  def plan_rollout? = change? || (!record.production? && can?(:kill_production))

  private

  def environment = @environment ||= EnvironmentPolicy.new(membership, record.environment)
end
