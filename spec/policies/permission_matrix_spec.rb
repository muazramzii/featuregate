require "rails_helper"

# Every role against every guarded action, written out by hand rather than
# derived from Permissions::MATRIX so that a change there has to be made twice.
RSpec.describe "Permission matrix" do
  workspace_actions = {
    [ :organization, :show? ] => %w[owner admin developer qa release_manager viewer],
    [ :organization, :update? ] => %w[owner],
    [ :organization, :purge_audit? ] => %w[owner],
    [ :project, :create? ] => %w[owner admin],
    [ :project, :update? ] => %w[owner admin],
    [ :project, :archive? ] => %w[owner admin],
    [ :member, :update? ] => %w[owner admin],
    [ :member, :destroy? ] => %w[owner admin],
    [ :owner_member, :update? ] => %w[owner],
    [ :owner_member, :destroy? ] => %w[owner],
    [ :invitation, :create? ] => %w[owner admin],
    [ :owner_invitation, :create? ] => %w[owner],
    [ :api_key, :show? ] => %w[owner admin developer qa release_manager viewer],
    [ :api_key, :create? ] => %w[owner admin],
    [ :api_key, :update? ] => %w[owner admin],
    [ :api_key, :destroy? ] => %w[owner admin],
    [ :flag, :show? ] => %w[owner admin developer qa release_manager viewer],
    [ :flag, :create? ] => %w[owner admin developer],
    [ :flag, :update? ] => %w[owner admin developer],
    [ :flag, :archive? ] => %w[owner admin developer],
    [ :segment, :create? ] => %w[owner admin developer],
    [ :segment, :update? ] => %w[owner admin developer],
    [ :segment, :archive? ] => %w[owner admin developer],
    [ :development, :edit? ] => %w[owner admin developer],
    [ :development, :kill? ] => %w[owner admin developer release_manager],
    [ :staging, :edit? ] => %w[owner admin developer qa],
    [ :staging, :kill? ] => %w[owner admin developer qa release_manager],
    [ :staging, :propose? ] => [],
    [ :staging, :preview? ] => %w[owner admin developer qa release_manager],
    [ :production, :edit? ] => [],
    [ :production, :propose? ] => %w[owner admin developer release_manager],
    [ :production, :plan_rollout? ] => %w[owner admin developer release_manager],
    [ :production, :kill? ] => %w[owner release_manager],
    [ :change_request, :review? ] => %w[owner release_manager],
    [ :change_request, :apply? ] => %w[owner release_manager],
    [ :change_request, :submit? ] => [],
    [ :change_request, :cancel? ] => %w[owner release_manager],
    [ :rollout_plan, :review? ] => %w[owner release_manager],
    [ :rollout_plan, :advance? ] => %w[owner release_manager],
    [ :rollout_plan, :resume? ] => %w[owner release_manager],
    [ :rollout_plan, :cancel? ] => %w[owner release_manager]
  }

  def self.records(workspace)
    outsider = workspace.organization.memberships.create!(user: FactoryBot.create(:user), role: "developer")
    flag = workspace.flag
    production = workspace.configure(workspace.config(flag, "production"), enabled: true)
    {
      organization: workspace.organization, project: workspace.project, flag: flag, production: production, segment: workspace.segment,
      development: workspace.config(flag, "development"), staging: workspace.config(flag, "staging"), member: outsider,
      owner_member: workspace.organization.memberships.create!(user: FactoryBot.create(:user), role: "owner"),
      invitation: workspace.organization.invitations.new(role: "qa"), owner_invitation: workspace.organization.invitations.new(role: "owner"),
      api_key: workspace.api_key.first,
      change_request: production.change_requests.new(requester: outsider.user), rollout_plan: production.rollout_plans.new(created_by: outsider.user)
    }
  end

  it "grants each action to exactly the documented roles" do
    workspace = TestWorkspace.new
    records = self.class.records(workspace)
    mistakes = workspace_actions.flat_map do |(name, action), allowed|
      Permissions::ROLES.filter_map do |role|
        granted = Pundit.policy!(workspace.member(role), records.fetch(name)).public_send(action)
        "#{role} #{granted ? 'can' : 'cannot'} #{action} on #{name}" if granted != allowed.include?(role)
      end
    end
    expect(mistakes).to be_empty
  end

  it "grants nothing on another workspace's records, even to an owner" do
    records = self.class.records(TestWorkspace.new)
    intruder = TestWorkspace.new.member("owner")
    leaks = workspace_actions.keys.select { |name, action| Pundit.policy!(intruder, records.fetch(name)).public_send(action) }
    expect(leaks).to be_empty
  end

  it "refuses to build a policy without a membership" do
    expect { Pundit.policy!(nil, TestWorkspace.new.project) }.to raise_error(Pundit::NotAuthorizedError)
    expect { Pundit.policy!(create(:user), TestWorkspace.new.project) }.to raise_error(Pundit::NotAuthorizedError)
  end
end
