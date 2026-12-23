class Organization < ApplicationRecord
  DEFAULTS = { "audit_retention_days" => 365, "metrics_retention_days" => 90, "stale_after_days" => 30, "demo" => false }.freeze
  RETENTION_RANGE = (7..3650)

  has_many :memberships, dependent: :restrict_with_error
  has_many :users, through: :memberships
  has_many :invitations, dependent: :restrict_with_error
  has_many :projects, dependent: :restrict_with_error
  has_many :audit_events, dependent: :restrict_with_error

  attr_readonly :slug

  validates :name, presence: true, length: { maximum: 120 }
  validates :slug, presence: true, uniqueness: true, length: { maximum: 63 }, format: { with: /\A[a-z0-9][a-z0-9-]*\z/ }
  validate :settings_are_in_range

  def self.available_slug(name)
    base = name.to_s.parameterize.first(50).presence || "workspace"
    return base unless exists?(slug: base)

    "#{base}-#{SecureRandom.hex(3)}"
  end

  def to_param = slug

  def setting(name)
    settings.fetch(name.to_s, DEFAULTS.fetch(name.to_s))
  end

  def demo? = setting(:demo) == true

  def audit_retention_days = setting(:audit_retention_days)

  # The saved value, even while the settings form holds an unsaved one.
  def audit_retention_days_was = (settings_was || {}).fetch("audit_retention_days", DEFAULTS["audit_retention_days"])

  def metrics_retention_days = setting(:metrics_retention_days)

  def stale_after_days = setting(:stale_after_days)

  private

  def settings_are_in_range
    %w[audit_retention_days metrics_retention_days stale_after_days].each do |name|
      value = setting(name)
      next if value.is_a?(Integer) && RETENTION_RANGE.cover?(value)

      errors.add(:base, "#{name.humanize} must be between #{RETENTION_RANGE.min} and #{RETENTION_RANGE.max} days")
    end
  end
end
