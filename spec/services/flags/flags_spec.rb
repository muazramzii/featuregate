require "rails_helper"

RSpec.describe Flags do
  let(:workspace) { TestWorkspace.new }
  let(:flag) { workspace.flag }
  let(:staging) { workspace.config(flag, "staging") }
  let(:production) { workspace.config(flag, "production") }

  describe Flags::Create do
    it "starts switched off in every environment with its own salt" do
      configs = flag.flag_configs.to_a
      expect(configs.size).to eq(3)
      expect(configs).to all(have_attributes(enabled: false))
      expect(configs.map { |config| config.snapshot["salt"] }.uniq.size).to eq(3)
      expect(production.snapshot).to include("off_variation" => "off", "default_variation" => "off")
    end

    it "checks typed variations and rolls everything back on failure" do
      good = [ { key: "small", name: "Small", value: 10 }, { key: "large", name: "Large", value: 99.5 } ]
      expect(workspace.flag(key: "page-size", value_type: "number", variations: good).flag_variations.map(&:value)).to eq([ 10, 99.5 ])
      expect { workspace.flag(key: "bad", value_type: "number", variations: [ good.first, { key: "x", name: "", value: "text" } ]) }.to raise_error(ActiveRecord::RecordInvalid, /finite number/)
      expect { workspace.flag(key: "one", value_type: "string", variations: [ { key: "a", name: "", value: "a" } ]) }.to raise_error(DomainError::Invalid, /between 2 and 20/)
      expect(FeatureFlag.where(key: %w[bad one])).to be_empty
    end

    it "keeps keys unique inside a project only" do
      flag
      expect { workspace.flag }.to raise_error(ActiveRecord::RecordInvalid, /already been taken/)
      expect { TestWorkspace.new.flag }.not_to raise_error
    end
  end

  describe Flags::ConfigWriter do
    def write(config, kind: "edit", expected: config.current_version_id, &block)
      described_class.new(config).commit(expected_version_id: expected, kind: kind, actor: workspace.user("owner"), reason: "r", &block)
    end

    it "appends a version, moves the pointer and queues one outbox event" do
      version = write(staging) { |snapshot| snapshot.merge("enabled" => true) }
      expect(staging.reload).to have_attributes(enabled: true, current_version_id: version.id)
      expect(version.version_number).to eq(2)
      expect(staging.propagation_event).to be_present
      expect(OutboxDispatchJob).to have_been_enqueued
    end

    it "refuses unreviewed production edits" do
      expect { write(production) { |snapshot| snapshot.merge("enabled" => true) } }.to raise_error(DomainError::ApprovalRequired)
      expect { write(production, kind: "rollback") { |snapshot| snapshot.merge("enabled" => true) } }.to raise_error(DomainError::ApprovalRequired)
    end

    it "leaves no trace when anything fails" do
      staging
      counts = -> { [ FlagVersion.count, AuditEvent.count, OutboxEvent.count, staging.reload.current_version_id ] }
      before = counts.call
      expect { write(staging) { |snapshot| snapshot.merge("off_variation" => "gone") } }.to raise_error(DomainError::Invalid)
      allow(Outbox).to receive(:publish!).and_raise(ActiveRecord::StatementInvalid)
      expect { write(staging) { |snapshot| snapshot.merge("enabled" => true) } }.to raise_error(ActiveRecord::StatementInvalid)
      expect(counts.call).to eq(before)
    end

    it "rejects stale and empty writes" do
      old = staging.current_version_id
      write(staging) { |snapshot| snapshot.merge("enabled" => true) }
      expect { write(staging, expected: old) { |snapshot| snapshot } }.to raise_error(DomainError::StaleVersion)
      expect { write(staging) { |snapshot| snapshot } }.to raise_error(DomainError::InvalidState, /Nothing to save/)
    end
  end

  describe Flags::KillSwitch do
    before { workspace.configure(production, enabled: true) }

    it "turns the flag off without review and records why" do
      described_class.call(config: production, membership: workspace.member("release_manager"), reason: "Checkout errors")
      expect(production.reload).not_to be_enabled
      expect(production.current_version).to have_attributes(change_kind: "kill_switch", reason: "Checkout errors")
      expect(AuditEvent.find_by(action: "flag_config.kill_switch")).to have_attributes(reason: "Checkout errors", before: include("enabled" => true), after: include("enabled" => false))
    end

    it "needs a reason, a permitted role and a flag that is on" do
      expect { described_class.call(config: production, membership: workspace.member("owner"), reason: " ") }.to raise_error(DomainError::Invalid)
      %w[admin developer qa viewer].each do |role|
        expect { described_class.call(config: production, membership: workspace.member(role), reason: "x") }.to raise_error(Pundit::NotAuthorizedError)
      end
      described_class.call(config: production, membership: workspace.member("owner"), reason: "x")
      expect { described_class.call(config: production, membership: workspace.member("owner"), reason: "x") }.to raise_error(DomainError::InvalidState, /already off/)
    end

    it "makes pending production requests stale" do
      request = Releases::ChangeRequestWorkflow.propose!(config: production, membership: workspace.member("developer"), base_version_id: production.current_version_id, reason: "x") { |s| s.merge("default_variation" => "on") }
      described_class.call(config: production, membership: workspace.member("owner"), reason: "x")
      expect(request.reload).to be_stale
    end
  end

  describe Flags::Rollback do
    it "copies an old snapshot into a new version outside production" do
      first = staging.current_version
      workspace.configure(staging, enabled: true, default_variation: "on")
      version = described_class.call(config: staging, membership: workspace.member("developer"), target: first, base_version_id: staging.current_version_id, reason: "")
      expect(version).to have_attributes(version_number: 3, change_kind: "rollback", checksum: first.checksum)
      expect(staging.flag_versions.count).to eq(3)
    end

    it "asks for review in production" do
      first = production.current_version
      workspace.configure(production, enabled: true)
      request = described_class.call(config: production, membership: workspace.member("developer"), target: first, base_version_id: production.current_version_id, reason: "Regression")
      expect(request).to have_attributes(kind: "rollback", state: "pending", proposed_checksum: first.checksum)
      expect(production.reload).to be_enabled
    end

    it "refuses versions of another configuration" do
      expect {
        described_class.call(config: staging, membership: workspace.member("owner"), target: production.current_version, base_version_id: staging.current_version_id, reason: "")
      }.to raise_error(ArgumentError)
    end

    it "evaluates with the segment version that was pinned at the time" do
      segment = workspace.segment(conditions: [ condition("plan", "equals", "beta") ])
      workspace.configure(staging, enabled: true, rules: [ rule("Beta", segment_condition(segment), { "variation" => "on" }) ])
      Workspaces::Segments.new(workspace.member("owner")).revise!(segment, attributes: {}, conditions: [ condition("plan", "equals", "vip") ], base_version: 1)

      evaluate = ->(plan) { Evaluation::Service.new(workspace.environment("staging")).call([ Evaluation::Service::Request.new(flag_key: flag.key, default: nil) ], Evaluation::Context.parse("plan" => plan)).first.value }
      expect(evaluate.call("beta")).to be(true)
      expect(evaluate.call("vip")).to be(false)
      workspace.configure(staging, rules: [ rule("Beta", segment_condition(segment), { "variation" => "on" }) ])
      expect(evaluate.call("vip")).to be(true)
    end
  end

  describe Flags::Lifecycle do
    let(:lifecycle) { described_class.new(flag, workspace.member("developer")) }

    it "archives after confirmation, never while production is on" do
      workspace.configure(production, enabled: true)
      expect { lifecycle.archive!(confirmation: "wrong") }.to raise_error(DomainError::Invalid)
      expect { lifecycle.archive!(confirmation: flag.key) }.to raise_error(DomainError::InvalidState, /production/)
      Flags::KillSwitch.call(config: production, membership: workspace.member("owner"), reason: "x")
      lifecycle.archive!(confirmation: flag.key)
      expect(flag.reload).to be_archived
      expect { workspace.configure(staging, enabled: true) }.to raise_error(DomainError::InvalidState, /Restore/)
      lifecycle.restore!
      expect(flag.reload.lifecycle).to eq("active")
    end

    it "closes open work when archiving" do
      request = Releases::ChangeRequestWorkflow.propose!(config: production, membership: workspace.member("developer"), base_version_id: production.current_version_id, reason: "x") { |s| s.merge("enabled" => true) }
      lifecycle.archive!(confirmation: flag.key)
      expect(request.reload).to be_stale
    end

    it "only removes variations nothing serves, and archives referenced ones" do
      sizes = %w[s m l].map { |key| { key: key, name: key, value: key } }
      sized = workspace.flag(key: "size", value_type: "string", variations: sizes)
      editor = described_class.new(sized, workspace.member("developer"))
      by_key = -> { sized.flag_variations.reload.index_by(&:key) }

      expect { editor.remove_variation!(by_key.call["l"]) }.to raise_error(DomainError::InvalidState, /still served in Development, Staging, and Production/)
      editor.remove_variation!(by_key.call["s"])
      expect(by_key.call["s"].archived_at).to be_present

      editor.add_variation!(key: "xl", name: "XL", value: "xl")
      editor.remove_variation!(by_key.call["xl"])
      expect(by_key.call).not_to have_key("xl")
      expect { lifecycle.add_variation!(key: "maybe", name: "", value: true) }.to raise_error(DomainError::InvalidState, /exactly two/)
    end
  end
end
