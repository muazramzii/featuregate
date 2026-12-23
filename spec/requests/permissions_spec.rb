require "rails_helper"

# Buttons are hidden for people who can't use them. These specs send the
# requests anyway, because hiding a button is not a permission check.
RSpec.describe "Permissions over HTTP" do
  let(:workspace) { TestWorkspace.new }
  let(:flag) { workspace.flag }
  let(:production) { workspace.config(flag, :production) }
  let(:staging) { workspace.config(flag, :staging) }

  def as(role)
    sign_in workspace.user(role)
    yield
    response.status
  end

  def allowed_roles
    Permissions::ROLES.select { |role| as(role) { yield role } != 403 }
  end

  def flag_url(environment, action = nil) = [ environment_path_for(workspace, environment), "flags", flag.key, action ].compact.join("/")

  it "allows exactly the roles in the matrix, per action" do
    base = workspace_path_for(workspace)
    toggle = ->(environment, config) { post flag_url(environment, "toggle"), params: { enabled: "true", base_version_id: config.reload.current_version_id, reason: "Try" } }

    expectations = {
      %w[owner admin developer] => {
        "create a flag" => ->(role) { post "#{environment_path_for(workspace, :staging)}/flags", params: { flag: { key: "by-#{role.tr('_', '-')}", name: "New", value_type: "boolean", lifecycle: "active" } } },
        "edit development" => ->(_) { toggle.call(:development, workspace.config(flag, :development)) },
        "create a segment" => ->(role) { post "#{environment_path_for(workspace, :staging)}/segments", params: { segment: { key: "seg-#{role.tr('_', '-')}", name: "S" }, conditions: { "0" => { attribute: "plan", operator: "equals", value: "pro", value_type: "text" } } } }
      },
      %w[owner admin developer qa] => { "edit staging" => ->(_) { toggle.call(:staging, staging) } },
      %w[owner admin developer release_manager] => {
        "propose a production change" => ->(_) { toggle.call(:production, production) },
        "copy to production" => ->(_) { post flag_url(:production, "copy"), params: { from: "staging", copy: %w[state], reason: "Try" } }
      },
      %w[owner admin developer qa release_manager] => { "test a context" => ->(_) { post flag_url(:production, "preview"), params: { context: "{}" } } },
      %w[owner release_manager] => {
        "use the kill switch" => lambda { |_|
          workspace.configure(production, enabled: true) unless production.reload.enabled?
          post flag_url(:production, "kill"), params: { reason: "Stop" }
        }
      },
      %w[owner admin] => {
        "invite" => ->(role) { post "#{base}/invitations", params: { invitation: { email: "#{role}@invite.example", role: "viewer" } } },
        "create a project" => ->(role) { post "#{base}/projects", params: { project: { name: "P #{role}", key: "p-#{role.tr('_', '-')}" } } },
        "create an API key" => ->(role) { post "#{environment_path_for(workspace, :staging)}/api-keys", params: { api_key: { name: role, scopes: %w[evaluate], expires_in: "" } } }
      },
      %w[owner] => {
        "change settings" => ->(_) { patch "#{base}/settings", params: { organization: { name: workspace.organization.name, audit_retention_days: 365, metrics_retention_days: 90, stale_after_days: 30 } } },
        "purge the audit log" => ->(_) { post "#{base}/settings/purge_audit", params: { confirmation: "wrong" } }
      }
    }

    wrong = expectations.flat_map do |roles, actions|
      actions.filter_map do |name, action|
        actual = allowed_roles(&action)
        "#{name}: allowed #{actual.join(', ')}" unless actual == Permissions::ROLES & roles
      end
    end
    expect(wrong).to eq([])
  end

  describe "role escalation" do
    let(:base) { workspace_path_for(workspace) }

    it "lets nobody but an owner hand out the owner role" do
      admin = workspace.member(:admin)
      [ admin, workspace.member(:viewer) ].each do |target|
        expect(as(:admin) { patch "#{base}/members/#{target.id}", params: { membership: { role: "owner" } } }).to eq(403)
        expect(target.reload.role).not_to eq("owner")
      end
      expect(as(:admin) { post "#{base}/invitations", params: { invitation: { email: "x@example.com", role: "owner" } } }).to eq(403)
      expect(as(:owner) { patch "#{base}/members/#{admin.id}", params: { membership: { role: "owner" } } }).to eq(302)
      expect(admin.reload.role).to eq("owner")
    end

    it "does not let an admin touch an owner, or anyone promote themselves" do
      owner = workspace.member(:owner)
      workspace.member(:admin)
      expect(as(:admin) { patch "#{base}/members/#{owner.id}", params: { membership: { role: "viewer" } } }).to eq(403)
      expect(as(:admin) { delete "#{base}/members/#{owner.id}" }).to eq(403)
      %i[developer qa release_manager viewer].each do |role|
        expect(as(role) { patch "#{base}/members/#{workspace.member(role).id}", params: { membership: { role: "admin" } } }).to eq(403)
      end
    end

    it "keeps the last owner" do
      owner = workspace.member(:owner)
      as(:owner) { delete "#{base}/members/#{owner.id}" }
      as(:owner) { patch "#{base}/members/#{owner.id}", params: { membership: { role: "viewer" } } }
      expect(owner.reload.role).to eq("owner")
    end

    it "ignores fields that are not part of a form" do
      as(:developer) { patch "/profile", params: { user: { name: "Dev", role: "owner", email: "changed@example.com", encrypted_password: "x" } } }
      expect(workspace.user(:developer).reload.name).to eq("Dev")
      expect(workspace.user(:developer).email).not_to eq("changed@example.com")

      as(:owner) { patch "#{environment_path_for(workspace, :staging)}/flags/#{flag.key}", params: { flag: { name: "Renamed", key: "other-key", value_type: "json", project_id: 0, archived_at: Time.current, lifecycle: "active" } } }
      expect(flag.reload).to have_attributes(name: "Renamed", key: "new-checkout", value_type: "boolean", archived_at: nil)
    end
  end
end
