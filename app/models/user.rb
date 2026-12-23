class User < ApplicationRecord
  THEMES = %w[system light dark].freeze

  devise :database_authenticatable, :registerable, :recoverable, :rememberable, :validatable, :lockable, :timeoutable

  has_many :memberships, dependent: :restrict_with_error
  has_many :organizations, through: :memberships

  validates :name, presence: true, length: { maximum: 120 }
  validates :theme, inclusion: { in: THEMES }

  def initials
    name.split.first(2).map { |part| part[0] }.join.upcase
  end
end
