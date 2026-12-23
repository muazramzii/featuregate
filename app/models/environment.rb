class Environment < ApplicationRecord
  include Keyed

  KINDS = %w[development staging production].freeze

  belongs_to :project
  has_many :flag_configs, dependent: :restrict_with_error
  has_many :api_keys, dependent: :restrict_with_error

  attr_readonly :kind, :production

  before_validation { self.production = (kind == "production") }

  validates :key, uniqueness: { scope: :project_id }
  validates :kind, inclusion: { in: KINDS }

  delegate :organization_id, :organization, to: :project
end
