# The single source of truth for what each workspace role may do. Policies ask
# this module; the Settings page renders it.
module Permissions
  ROLES = %w[owner admin developer qa release_manager viewer].freeze

  MATRIX = {
    view: ROLES,
    preview: %w[owner admin developer qa release_manager],
    manage_workspace: %w[owner],
    manage_members: %w[owner admin],
    manage_projects: %w[owner admin],
    manage_api_keys: %w[owner admin],
    manage_flags: %w[owner admin developer],
    manage_segments: %w[owner admin developer],
    edit_development: %w[owner admin developer],
    edit_staging: %w[owner admin developer qa],
    propose_production: %w[owner admin developer release_manager],
    review_production: %w[owner release_manager],
    kill_production: %w[owner release_manager]
  }.freeze

  DESCRIPTIONS = {
    view: "View flags, releases, analytics and audit log",
    preview: "Test flag rules with a sample context",
    manage_workspace: "Change workspace settings, retention and audit purge",
    manage_members: "Invite, remove and change roles of non-owners",
    manage_projects: "Create, edit and archive projects and environments",
    manage_api_keys: "Create, rotate and revoke API keys",
    manage_flags: "Create, edit and archive flags and variations",
    manage_segments: "Create and revise segments",
    edit_development: "Change development configuration directly",
    edit_staging: "Change staging configuration directly",
    propose_production: "Propose production changes and rollouts",
    review_production: "Approve and apply production changes proposed by someone else",
    kill_production: "Use the production kill switch"
  }.freeze

  ROLE_LABELS = {
    "owner" => "Owner", "admin" => "Admin", "developer" => "Developer", "qa" => "QA",
    "release_manager" => "Release manager", "viewer" => "Viewer"
  }.freeze

  def self.allow?(role, capability)
    MATRIX.fetch(capability.to_sym).include?(role.to_s)
  end

  def self.label(role) = ROLE_LABELS.fetch(role.to_s)
end
