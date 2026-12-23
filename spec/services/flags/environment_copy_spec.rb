require "rails_helper"

RSpec.describe Flags::EnvironmentCopy do
  let(:workspace) { TestWorkspace.new }
  let(:flag) { workspace.flag }
  let(:staging) { workspace.config(flag, "staging") }
  let(:production) { workspace.config(flag, "production") }
  let(:testers) { rule("Test accounts", condition("targeting_key", "in", %w[qa-1 qa-2]), { "variation" => "on" }) }
  let(:beta) { rule("Beta", condition("plan", "equals", "beta"), { "variation" => "on" }) }
  let(:malaysia) { rule("Malaysia", condition("country", "equals", "MY"), { "variation" => "on" }) }

  def copy(from: staging, to: production) = described_class.new(source: from.reload, target: to.reload)

  def call(copy, picks, by: "developer", source_version_id: copy.source.current_version_id, base_version_id: copy.target.current_version_id, reason: "Tested for a week")
    copy.call(membership: workspace.member(by), picks: picks, source_version_id: source_version_id, base_version_id: base_version_id, reason: reason)
  end

  def names(snapshot) = snapshot["rules"].pluck("name")

  describe "what differs" do
    it "lists each difference once and leaves out what is the same" do
      workspace.configure(staging, enabled: true, default_variation: "on", rules: [ testers, beta ])
      workspace.configure(production, rules: [ beta, malaysia ])
      expect(copy.differences.map(&:key)).to eq(%w[state default rule:malaysia rule:test-accounts])
      expect(copy(from: production, to: staging).differences.find { |item| item.key == "rule:malaysia" }).not_to be_removal
    end

    it "finds nothing between equal configurations, whatever their salts are" do
      expect(staging.snapshot["salt"]).not_to eq(production.snapshot["salt"])
      expect(copy.differences).to be_empty
    end

    it "recognises a rule that was typed in twice by its name" do
      workspace.configure(staging, rules: [ beta.merge("id" => "typed-in-staging", "serve" => { "variation" => "off" }), testers.merge("id" => "also-staging") ])
      workspace.configure(production, rules: [ beta.merge("id" => "typed-in-production"), testers.merge("id" => "also-production") ])
      expect(copy.differences.map(&:key)).to eq(%w[rule:typed-in-production])
      expect(copy.differences.first.entries.map(&:kind)).to eq([ :changed ])
    end

    it "suggests nothing that could surprise people in the target" do
      workspace.configure(staging, enabled: true, default_variation: "on", rules: [ beta ])
      workspace.configure(production, rules: [ malaysia ])
      expect(copy.suggested).to eq(%w[default rule:beta])

      workspace.configure(production, enabled: true)
      Releases::RolloutWorkflow.create!(config: production, membership: workspace.member("developer"), base_version_id: production.current_version_id, variation: "on", reason: "Slowly",
        steps: [ Releases::RolloutWorkflow::StepInput.new(basis_points: 1_000, scheduled_at: nil) ])
      expect(copy.suggested).to eq(%w[rule:beta])
    end
  end

  describe "copying to production" do
    before { workspace.configure(staging, enabled: true, default_weights: { "on" => 5_000, "off" => 5_000 }, rules: [ testers, beta ]) }

    it "asks for review and changes nothing until someone else applies it" do
      request = call(copy, %w[state rule:beta])
      expect(request).to have_attributes(state: "pending", kind: "copy", source_version: staging.current_version, reason: "Tested for a week")
      expect(production.reload.current_version.version_number).to eq(1)

      workflow = ->(role) { Releases::ChangeRequestWorkflow.new(request, workspace.member(role)) }
      expect { workflow.call("developer").approve! }.to raise_error(Pundit::NotAuthorizedError)
      workflow.call("release_manager").approve!
      workflow.call("release_manager").apply!
      expect(production.reload.snapshot).to include("enabled" => true, "default_weights" => nil, "rules" => [ beta ])
      expect(AuditEvent.find_by(action: "change_request.submitted").after).to include("copied_from" => "Staging version 2")
    end

    it "keeps the salt of the target, so nobody changes sides of a percentage" do
      salt = production.snapshot["salt"]
      expect(call(copy, copy.differences.map(&:key)).proposed_snapshot).to include("salt" => salt, "default_weights" => { "on" => 5_000, "off" => 5_000 })
    end

    it "refuses versions that are no longer current" do
      seen = staging.current_version_id
      workspace.configure(staging, rules: [ beta ])
      expect { call(copy, %w[rule:beta], source_version_id: seen) }.to raise_error(DomainError::StaleVersion)

      seen = production.current_version_id
      workspace.configure(production, default_variation: "on")
      expect { call(copy, %w[rule:beta], base_version_id: seen) }.to raise_error(DomainError::StaleVersion)
      expect(ChangeRequest.count).to eq(0)
    end

    it "needs a choice, a reason and permission to propose" do
      expect { call(copy, []) }.to raise_error(DomainError::Invalid, /at least one/)
      expect { call(copy, %w[salt rule:unknown schema]) }.to raise_error(DomainError::Invalid, /at least one/)
      expect { call(copy, %w[state], reason: " ") }.to raise_error(ActiveRecord::RecordInvalid, /Reason/)
      expect { call(copy, %w[state], by: "qa") }.to raise_error(Pundit::NotAuthorizedError)
      expect(ChangeRequest.count).to eq(0)
    end

    it "stops at the limit of rules" do
      many = ->(name) { Array.new(12) { |index| rule("#{name} #{index}", condition("plan", "equals", "p#{index}"), { "variation" => "on" }) } }
      workspace.configure(staging, rules: many.call("Staging"))
      workspace.configure(production, rules: many.call("Production"))
      expect { call(copy, copy.suggested) }.to raise_error(DomainError::Invalid, /at most 20 rules/)
    end
  end

  it "writes a new version outside production and says where it came from" do
    development = workspace.config(flag, "development")
    workspace.configure(development, enabled: true)
    version = call(copy(from: development, to: staging), %w[state], by: "qa", reason: "")
    expect(version).to have_attributes(version_number: 2, change_kind: "copy", reason: "Copied from Development version 2")
    expect { call(copy(from: development, to: staging), %w[state], by: "viewer") }.to raise_error(DomainError::Invalid)
    workspace.configure(development, default_variation: "on")
    expect { call(copy(from: development, to: staging), %w[default], by: "viewer") }.to raise_error(Pundit::NotAuthorizedError)
  end

  it "brings along a variation that the target has never served" do
    sizes = workspace.flag(key: "size", value_type: "number", variations: [ { key: "small", name: "", value: 1 }, { key: "large", name: "", value: 9 } ])
    from, to = %w[staging production].map { |name| workspace.config(sizes, name) }
    Flags::Lifecycle.new(sizes, workspace.member("owner")).add_variation!(key: "huge", name: "", value: 99)
    workspace.configure(from, variations: sizes.reload.flag_variations.map(&:to_snapshot), default_variation: "huge")

    expect(call(copy(from: from, to: to), %w[default]).proposed_snapshot).to include("default_variation" => "huge",
      "variations" => [ { "key" => "small", "value" => 1 }, { "key" => "large", "value" => 9 }, { "key" => "huge", "value" => 99 } ])
  end

  it "refuses configurations of different flags" do
    other = workspace.config(workspace.flag(key: "other"), "staging")
    expect { copy(from: other) }.to raise_error(ArgumentError)
    expect { copy(from: production) }.to raise_error(ArgumentError)
  end

  # Many made-up pairs of rule lists instead of a few chosen ones.
  describe "any two lists of rules" do
    let(:random) { Random.new(7) }

    def configs(seed)
      random = Random.new(seed)
      Array.new(2) do
        ids = %w[a b c d e f].sample(random.rand(0..6), random: random)
        rules = ids.map { |id| rule(id, condition("plan", "equals", %w[x y].sample(random: random)), { "variation" => "on" }) }
        snapshot = staging.snapshot.merge("rules" => rules, "enabled" => random.rand(2).zero?, "salt" => Snapshots.new_salt)
        FlagConfig.new(feature_flag: flag, id: random.rand(1..10**9), current_version: FlagVersion.new(snapshot: snapshot))
      end
    end

    it "become equal when every difference is copied, and never lose or repeat a rule" do
      300.times do |seed|
        source, target = configs(seed)
        copy = described_class.new(source: source, target: target)
        keys = copy.differences.map(&:key)
        everything = copy.send(:merge, target.snapshot, keys)
        expect(everything.except("salt")).to eq(source.snapshot.except("salt")), "seed #{seed}"
        expect(everything["salt"]).to eq(target.snapshot["salt"])
        expect(copy.send(:merge, target.snapshot, [])).to eq(target.snapshot), "seed #{seed}"

        # A partial copy has exactly the picked rules of one side and the others of the other side.
        picks = keys.sample(random.rand(0..keys.size), random: random)
        result = names(copy.send(:merge, target.snapshot, picks))
        wanted = %w[a b c d e f].select { |id| names((picks.include?("rule:#{id}") ? source : target).snapshot).include?(id) }
        expect(result).to match_array(wanted), "seed #{seed}: #{picks}"

        # Whatever was not picked keeps its order in the target.
        next if picks.include?("order")

        kept = names(target.snapshot) & result
        expect(result & kept).to eq(kept), "seed #{seed}: #{picks}"
      end
    end
  end
end
