class FlagConfig < ApplicationRecord
  belongs_to :project
  belongs_to :feature_flag
  belongs_to :environment
  belongs_to :current_version, class_name: "FlagVersion", optional: true
  has_many :flag_versions, dependent: :restrict_with_error
  has_many :change_requests, dependent: :restrict_with_error
  has_many :rollout_plans, dependent: :restrict_with_error
  has_many :evaluation_buckets, dependent: :restrict_with_error
  has_many :outcome_buckets, dependent: :restrict_with_error

  delegate :organization_id, :organization, to: :project
  delegate :production?, to: :environment

  def snapshot = current_version.snapshot

  def open_rollout_plan
    rollout_plans.open.first
  end

  # The outbox row written with the current version. Unprocessed means that
  # open dashboards and cached statistics have not been told about it yet.
  def propagation_event
    OutboxEvent.find_by(dedupe_key: OutboxEvent.config_key(current_version_id))
  end
end
