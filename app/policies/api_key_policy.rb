class ApiKeyPolicy < ApplicationPolicy
  def create? = can?(:manage_api_keys)

  def update? = can?(:manage_api_keys)

  def destroy? = can?(:manage_api_keys)
end
