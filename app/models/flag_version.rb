class FlagVersion < ApplicationRecord
  include AppendOnly

  KINDS = %w[initial edit approved_change rollout_step brake kill_switch rollback copy].freeze

  belongs_to :flag_config
  belongs_to :created_by, class_name: "User", optional: true

  validates :change_kind, inclusion: { in: KINDS }

  def author_name = created_by&.name || (change_kind == "brake" ? "Automatic brake" : "Scheduled rollout")
end
