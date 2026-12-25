class Membership < ApplicationRecord
  belongs_to :organization
  belongs_to :user

  validates :role, inclusion: { in: Permissions::ROLES }
  validates :user_id, uniqueness: { scope: :organization_id }

  scope :owners, -> { where(role: "owner") }

  def owner? = role == "owner"

  def can?(capability) = Permissions.allow?(role, capability) && !Demo.locks?(organization, capability)
end
