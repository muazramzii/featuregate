class User < ApplicationRecord
  THEMES = %w[system light dark].freeze

  devise :database_authenticatable, :registerable, :recoverable, :rememberable, :validatable, :lockable, :timeoutable

  has_many :memberships, dependent: :restrict_with_error
  has_many :organizations, through: :memberships

  validates :name, presence: true, length: { maximum: 120 }
  validates :theme, inclusion: { in: THEMES }
  validate :shared_account_stays_the_same, on: :update

  def initials
    name.split.first(2).map { |part| part[0] }.join.upcase
  end

  # Wrong guesses must not keep everyone else out of a shared demo account.
  def access_locked? = super && !Demo.shared?(self)

  private

  def shared_account_stays_the_same
    return unless name_changed? || email_changed? || encrypted_password_changed?

    errors.add(:base, "This demo account is shared, so its name and password stay the same") if Demo.shared?(self)
  end
end
