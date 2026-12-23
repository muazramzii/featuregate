# Records addressed by a human-chosen, immutable key within a parent scope.
module Keyed
  extend ActiveSupport::Concern

  KEY_FORMAT = /\A[a-z0-9][a-z0-9._-]*\z/

  included do
    attr_readonly :key
    validates :key, presence: true, length: { maximum: 64 }
    validates :key, format: {
      with: KEY_FORMAT,
      message: "must start with a letter or number and use only lowercase letters, numbers, dots, dashes and underscores"
    }, allow_blank: true
    validates :name, presence: true, length: { maximum: 120 }
  end

  def to_param = key
end
