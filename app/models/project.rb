class Project < ApplicationRecord
  include Keyed

  belongs_to :organization
  has_many :environments, -> { order(:position, :id) }, dependent: :restrict_with_error, inverse_of: :project
  has_many :feature_flags, dependent: :restrict_with_error
  has_many :segments, dependent: :restrict_with_error
  has_many :flag_configs, dependent: :restrict_with_error

  validates :key, uniqueness: { scope: :organization_id }

  scope :active, -> { where(archived_at: nil) }

  def archived? = archived_at.present?
end
