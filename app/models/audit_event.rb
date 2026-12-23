class AuditEvent < ApplicationRecord
  include AppendOnly

  belongs_to :organization
  belongs_to :actor, class_name: "User", optional: true
  belongs_to :project, optional: true
  belongs_to :environment, optional: true

  scope :newest_first, -> { order(created_at: :desc, id: :desc) }

  def actor_name = actor&.name || "System"
end
