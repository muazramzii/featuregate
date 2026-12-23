require "rails_helper"

RSpec.describe Workspaces do
  let(:workspace) { TestWorkspace.new }

  describe Workspaces::Create do
    it "creates the workspace, owner, project and environments together" do
      expect(workspace.project.environments.map { |env| [ env.key, env.production ] }).to eq([ [ "development", false ], [ "staging", false ], [ "production", true ] ])
      expect(workspace.member("owner")).to be_owner
    end

    it "creates nothing when the project is invalid" do
      user = create(:user)
      expect { described_class.call(user: user, name: "Acme", project_name: "") }.to raise_error(ActiveRecord::RecordInvalid)
      expect(Organization.where(name: "Acme")).to be_empty
      expect(user.memberships).to be_empty
    end
  end

  describe Workspaces::Members do
    let(:members) { described_class.new(workspace.member("owner")) }

    it "invites with a single-use, expiring link that only the invitee can use" do
      invitation, token = members.invite!(email: "new@example.test", role: "qa")
      expect(invitation.token_digest).not_to include(token)
      expect { described_class.accept!(token: token, user: create(:user)) }.to raise_error(DomainError::InvalidState, /different email/)

      invitee = create(:user, email: "New@Example.test")
      expect(described_class.accept!(token: token, user: invitee).role).to eq("qa")
      expect { described_class.accept!(token: token, user: invitee) }.to raise_error(DomainError::InvalidState, /no longer valid/)

      _, late = members.invite!(email: "late@example.test", role: "viewer")
      travel 8.days do
        expect { described_class.accept!(token: late, user: create(:user, email: "late@example.test")) }.to raise_error(DomainError::InvalidState)
        expect { members.invite!(email: "late@example.test", role: "viewer") }.not_to raise_error
      end
    end

    it "allows one open invitation per address and honours revocation" do
      invitation, token = members.invite!(email: "x@example.test", role: "viewer")
      expect { members.invite!(email: "X@example.test", role: "qa") }.to raise_error(DomainError::Invalid, /already an open invitation/)
      members.revoke!(invitation)
      expect { described_class.accept!(token: token, user: create(:user, email: "x@example.test")) }.to raise_error(DomainError::InvalidState)
      expect { members.invite!(email: workspace.user("qa").email, role: "qa") }.to raise_error(DomainError::Invalid, /already a member/)
    end

    it "always keeps an owner" do
      owner = workspace.member("owner")
      expect { members.change_role!(owner, "admin") }.to raise_error(DomainError::InvalidState, /at least one owner/)
      expect { members.remove!(owner) }.to raise_error(DomainError::InvalidState, /at least one owner/)
      members.change_role!(workspace.member("developer"), "owner")
      expect { members.change_role!(owner, "admin") }.not_to raise_error
    end

    it "stops admins from touching owners or creating them" do
      admin = described_class.new(workspace.member("admin"))
      expect { admin.change_role!(workspace.member("owner"), "viewer") }.to raise_error(Pundit::NotAuthorizedError)
      expect { admin.remove!(workspace.member("owner")) }.to raise_error(Pundit::NotAuthorizedError)
      expect { admin.change_role!(workspace.member("qa"), "owner") }.to raise_error(Pundit::NotAuthorizedError)
      expect { admin.invite!(email: "boss@example.test", role: "owner") }.to raise_error(Pundit::NotAuthorizedError)
      expect { admin.change_role!(workspace.member("qa"), "developer") }.not_to raise_error
    end

    it "clears flag ownership when a member leaves" do
      flag = workspace.flag(owner_id: workspace.user("developer").id)
      members.remove!(workspace.member("developer"))
      expect(flag.reload.owner).to be_nil
    end
  end

  describe Workspaces::ApiKeys do
    let(:keys) { described_class.new(workspace.member("admin")) }

    it "stores only a keyed digest and finds the key by its token" do
      key, token = workspace.api_key
      expect(token).to match(ApiKey::TOKEN_FORMAT)
      expect(key.attributes.values.map(&:to_s).join(" ")).not_to include(token.split("_", 3).last)
      expect(ApiKey.authenticate(token)).to eq(key)
      expect(ApiKey.authenticate("#{token[0..-2]}#{token[-1] == 'A' ? 'B' : 'A'}")).to be_nil
      expect([ nil, "", "fgk_x", "fgk_#{'a' * 12}_#{'b' * 43}" ].map { |bad| ApiKey.authenticate(bad) }).to all(be_nil)
    end

    it "rotates with and without a grace period" do
      key, old = workspace.api_key
      fresh, token = keys.rotate!(key, grace: 1.hour)
      expect([ ApiKey.authenticate(old), ApiKey.authenticate(token) ]).to eq([ key, fresh ])
      travel(61.minutes) { expect([ ApiKey.authenticate(old), ApiKey.authenticate(token) ]).to eq([ nil, fresh ]) }

      _, final = keys.rotate!(fresh)
      expect([ ApiKey.authenticate(token), ApiKey.authenticate(final) ]).to match([ nil, be_an(ApiKey) ])
    end

    it "revokes at once and refuses to expire in the past" do
      key, token = workspace.api_key
      keys.revoke!(key)
      expect(ApiKey.authenticate(token)).to be_nil
      expect { workspace.api_key(expires_at: 1.minute.ago) }.to raise_error(DomainError::Invalid)
    end

    it "keeps secrets out of the audit log" do
      _, token = workspace.api_key
      expect(AuditEvent.all.map(&:attributes).to_json).not_to include(token.split("_", 3).last)
    end

    it "writes last use at most once a minute" do
      key, = workspace.api_key
      freeze_time do
        key.touch_usage!
        expect(key.reload.last_used_at).to eq(Time.current)
      end
      first = key.reload.last_used_at
      travel(30.seconds) { key.touch_usage! }
      expect(key.reload.last_used_at).to eq(first)
    end
  end

  describe Workspaces::Segments do
    let(:segments) { described_class.new(workspace.member("developer")) }

    it "adds a version only when conditions change, and detects conflicts" do
      segment = workspace.segment
      same = segment.segment_versions.sole.conditions
      segments.revise!(segment, attributes: { name: "Renamed" }, conditions: same, base_version: 1)
      expect(segment.segment_versions.count).to eq(1)
      segments.revise!(segment, attributes: {}, conditions: [ condition("plan", "equals", "vip") ], base_version: 1)
      expect(segment.latest_version.version_number).to eq(2)
      expect { segments.revise!(segment, attributes: {}, conditions: same, base_version: 1) }.to raise_error(DomainError::StaleVersion)
    end

    it "will not archive a segment that a live rule uses" do
      segment = workspace.segment
      config = workspace.config(workspace.flag, "staging")
      workspace.configure(config, rules: [ rule("Beta", segment_condition(segment), { "variation" => "on" }) ])
      expect { segments.archive!(segment) }.to raise_error(DomainError::InvalidState, /new-checkout/)
      workspace.configure(config, rules: [])
      expect { segments.archive!(segment) }.to change { segment.reload.archived? }.to(true)
    end
  end

  describe Workspaces::Projects do
    let(:projects) { described_class.new(workspace.project, workspace.member("admin")) }

    it "configures existing flags in a new environment" do
      flag = workspace.flag
      environment = projects.add_environment!(name: "EU production", key: "production-eu", kind: "production")
      expect(environment).to be_production
      expect(flag.config_for(environment)).to have_attributes(enabled: false)
    end

    it "archives only when nothing is on in production" do
      config = workspace.configure(workspace.config(workspace.flag, "production"), enabled: true)
      expect { projects.archive!(confirmation: "storefront") }.to raise_error(DomainError::InvalidState, /1 flag still on/)
      Flags::KillSwitch.call(config: config, membership: workspace.member("owner"), reason: "x")
      expect { projects.archive!(confirmation: "nope") }.to raise_error(DomainError::Invalid)
      projects.archive!(confirmation: "storefront")
      expect(workspace.project.reload).to be_archived
    end
  end
end
