class ChangeRequest < ApplicationRecord
  STATES = %w[draft pending approved rejected applied cancelled stale].freeze
  OPEN_STATES = %w[draft pending approved].freeze

  belongs_to :flag_config
  belongs_to :base_version, class_name: "FlagVersion"
  belongs_to :applied_version, class_name: "FlagVersion", optional: true
  # Only for a copy: the version it was taken from in another environment.
  belongs_to :source_version, class_name: "FlagVersion", optional: true
  belongs_to :requester, class_name: "User"
  belongs_to :reviewer, class_name: "User", optional: true

  validates :state, inclusion: { in: STATES }
  validates :reason, presence: true, length: { maximum: 1000 }
  validates :review_note, length: { maximum: 1000 }

  scope :open, -> { where(state: OPEN_STATES) }
  scope :awaiting_review, -> { where(state: "pending") }

  delegate :organization_id, :organization, :environment, :feature_flag, to: :flag_config

  STATES.each { |name| define_method(:"#{name}?") { state == name } }

  def open? = OPEN_STATES.include?(state)

  # "Staging version 7", or nil when this is not a copy.
  def origin = source_version && "#{source_version.flag_config.environment.name} version #{source_version.version_number}"

  def intact? = Snapshots::Checksum.of(proposed_snapshot) == proposed_checksum
end
