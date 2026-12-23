# Builds a realistic workspace through the application's own services, so specs
# start from states the product can really reach.
class TestWorkspace
  include FactoryBot::Syntax::Methods

  attr_reader :organization, :project

  def initialize(name: "Test Workspace #{SecureRandom.hex(3)}")
    @owner = FactoryBot.create(:user)
    @organization = Workspaces::Create.call(user: @owner, name: name, project_name: "Storefront")
    @project = @organization.projects.first
    @members = { "owner" => @organization.memberships.first }
  end

  # One membership per role, created on first use.
  def member(role)
    @members[role.to_s] ||= @organization.memberships.create!(user: FactoryBot.create(:user), role: role.to_s)
  end

  def user(role) = member(role).user

  def environment(key) = project.environments.find_by!(key: key.to_s)

  def flag(key: "new-checkout", value_type: "boolean", variations: [], **attributes)
    Flags::Create.call(project: project, membership: member("owner"), variations: variations,
      attributes: { key: key, name: key.titleize, value_type: value_type, **attributes })
  end

  def config(flag, environment_key) = flag.config_for(environment(environment_key))

  # Puts a configuration in place in any environment, including production,
  # without walking through review each time.
  def configure(config, kind: nil, **changes)
    config.reload
    Flags::ConfigWriter.new(config).commit(expected_version_id: config.current_version_id, actor: user("owner"), reason: "Test setup",
      kind: kind || (config.production? ? "approved_change" : "edit")) { |snapshot| snapshot.merge(changes.transform_keys(&:to_s)) }
    config.reload
  end

  def segment(key: "beta-testers", conditions: [ TestWorkspace.condition("plan", "equals", "beta") ])
    Workspaces::Segments.new(member("owner")).create!(project: project, attributes: { key: key, name: key.titleize }, conditions: conditions)
  end

  def api_key(environment_key = "production", scopes: ApiKey::SCOPES, **options)
    Workspaces::ApiKeys.new(member("owner")).issue!(environment: environment(environment_key), name: "Test key", scopes: scopes, **options)
  end

  def self.condition(attribute, operator, value)
    { "type" => "attribute", "attribute" => attribute, "operator" => operator, "value" => value }
  end

  def self.segment_condition(segment)
    version = segment.segment_versions.order(:version_number).last
    { "type" => "segment", "operator" => "in_segment", "segment_key" => segment.key, "segment_version" => version.version_number, "segment_version_id" => version.id }
  end

  def self.rule(name, conditions, serve, id: name.parameterize.first(40))
    { "id" => id, "name" => name, "conditions" => Array.wrap(conditions), "serve" => serve }
  end
end

module WorkspaceHelpers
  def condition(...) = TestWorkspace.condition(...)

  def segment_condition(...) = TestWorkspace.segment_condition(...)

  def rule(...) = TestWorkspace.rule(...)
end

RSpec.configure { |config| config.include WorkspaceHelpers }
