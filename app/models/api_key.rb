class ApiKey < ApplicationRecord
  SCOPES = %w[evaluate events].freeze
  TOKEN_FORMAT = /\Afgk_(?<prefix>[a-z0-9]{12})_(?<secret>[A-Za-z0-9_-]{43})\z/
  USAGE_RESOLUTION = 1.minute

  belongs_to :environment
  belongs_to :created_by, class_name: "User", optional: true
  belongs_to :rotated_from, class_name: "ApiKey", optional: true

  validates :name, presence: true, length: { maximum: 120 }
  validate :scopes_are_known

  scope :usable, ->(now = Time.current) {
    where(revoked_at: nil).merge(where(expires_at: nil).or(where(expires_at: now..)))
  }

  delegate :organization_id, :organization, :project, to: :environment

  class << self
    # Returns the unsaved key together with its token. The token is never stored.
    def build_with_token(**attributes)
      prefix = SecureRandom.alphanumeric(12).downcase
      secret = SecureRandom.urlsafe_base64(32)
      [ new(**attributes, public_prefix: prefix, secret_digest: digest(secret)), "fgk_#{prefix}_#{secret}" ]
    end

    def authenticate(token)
      match = TOKEN_FORMAT.match(token.to_s)
      return if match.nil?

      candidate = usable.includes(environment: :project).find_by(public_prefix: match[:prefix])
      # Compare against something even when the prefix is unknown so that both
      # paths take the same time.
      expected = candidate&.secret_digest || digest("no-such-key")
      matches = ActiveSupport::SecurityUtils.secure_compare(expected, digest(match[:secret]))
      candidate if candidate && matches
    end

    def digest(secret)
      OpenSSL::HMAC.hexdigest("SHA256", Rails.configuration.x.api_key_pepper, secret)
    end
  end

  def status
    return "revoked" if revoked_at
    return "expired" if expires_at&.past?

    "active"
  end

  def scope?(name) = scopes.include?(name.to_s)

  # Written at most once a minute per key to keep evaluation traffic from
  # turning into a stream of updates to the same row.
  def touch_usage!(now = Time.current)
    return if last_used_at && last_used_at > now - USAGE_RESOLUTION

    self.class.where(id: id).where("last_used_at IS NULL OR last_used_at <= ?", now - USAGE_RESOLUTION)
      .update_all(last_used_at: now)
  end

  private

  def scopes_are_known
    errors.add(:scopes, "must include at least one of: #{SCOPES.join(', ')}") if scopes.blank? || (scopes - SCOPES).any?
  end
end
