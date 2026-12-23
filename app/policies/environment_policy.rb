class EnvironmentPolicy < ApplicationPolicy
  # May this member change configuration here without asking anyone?
  def edit_directly?
    return false if record.production?

    can?(record.kind == "staging" ? :edit_staging : :edit_development)
  end

  def propose? = record.production? && can?(:propose_production)

  def kill?
    record.production? ? can?(:kill_production) : (edit_directly? || can?(:kill_production))
  end

  def review? = can?(:review_production)

  def preview? = can?(:preview)
end
