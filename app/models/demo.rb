# The made-up workspace that comes with the project. The sign-in page offers its
# accounts in development and on a public demo, where everybody uses the same
# password. A public demo therefore also refuses whatever would lock the other
# visitors out: new passwords, changed members, and archived projects.
module Demo
  SLUG = "meranti-labs"
  EMAIL_DOMAIN = "meranti.example"
  DEVELOPMENT_PASSWORD = "meranti-demo-only"
  LOCKED = %i[manage_workspace manage_members manage_projects].freeze

  # What each account is good for, in the order the sign-in page lists them.
  ROLES = {
    "developer" => "Edits staging, proposes production changes",
    "release_manager" => "Approves changes, runs rollouts, has the kill switch",
    "owner" => "Proposes, approves and manages API keys",
    "admin" => "Proposes changes and manages API keys, but can't approve",
    "qa" => "Edits staging only",
    "viewer" => "Reads only"
  }.freeze

  module_function

  def public? = Rails.configuration.x.public_demo

  def offered? = Demo.public? || Rails.env.development?

  def password
    Rails.env.production? ? ENV.fetch("DEMO_PASSWORD") : ENV.fetch("DEMO_PASSWORD", DEVELOPMENT_PASSWORD)
  end

  # Leaves out accounts that the shown password doesn't open, for example after
  # someone changed it on their own computer.
  def memberships
    return [] unless Demo.offered?

    Membership.joins(:organization, :user).includes(:user).where(organizations: { slug: SLUG })
      .select { |membership| address?(membership.user.email) && opens?(membership.user) }
      .sort_by { |membership| [ ROLES.keys.index(membership.role), membership.id ] }
  end

  def address?(email) = email.to_s.strip.downcase.end_with?("@#{EMAIL_DOMAIN}")

  def shared?(user) = Demo.public? && user.persisted? && user.organizations.exists?(slug: SLUG)

  def locks?(organization, capability) = Demo.public? && LOCKED.include?(capability.to_sym) && organization.demo?

  # Checking a password is slow on purpose, so the answer is kept until either
  # side of the comparison changes.
  def opens?(user)
    digest = Digest::SHA256.hexdigest("#{Demo.password}:#{user.encrypted_password}")
    Rails.cache.fetch("demo-password/#{digest}", expires_in: 1.week) { user.valid_password?(Demo.password) }
  end
end
