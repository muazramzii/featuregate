class Invitation < ApplicationRecord
  LIFETIME = 7.days

  belongs_to :organization
  belongs_to :inviter, class_name: "User"

  validates :email, presence: true, format: { with: URI::MailTo::EMAIL_REGEXP }
  validates :role, inclusion: { in: Permissions::ROLES }

  scope :open, -> { where(accepted_at: nil, revoked_at: nil) }

  # Only a digest is stored, so a database leak does not reveal usable links.
  def self.digest(token) = OpenSSL::Digest::SHA256.hexdigest(token.to_s)

  def self.find_by_token(token) = find_by(token_digest: digest(token))

  def expired? = expires_at.past?

  def usable? = accepted_at.nil? && revoked_at.nil? && !expired?

  def status
    return "accepted" if accepted_at
    return "revoked" if revoked_at

    expired? ? "expired" : "open"
  end
end
