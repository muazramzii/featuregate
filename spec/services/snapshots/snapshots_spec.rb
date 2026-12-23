require "rails_helper"

RSpec.describe Snapshots do
  describe Snapshots::TypedValue do
    it "checks each value type" do
      expect(described_class.valid?(true, "boolean")).to be(true)
      expect(described_class.valid?("true", "boolean")).to be(false)
      expect(described_class.valid?(Float::NAN, "number")).to be(false)
      expect(described_class.valid?("x" * 9000, "string")).to be(false)
      expect(described_class.valid?({ "a" => [ 1 ] }, "json")).to be(true)
      expect(described_class.valid?("text", "json")).to be(false)
      expect(described_class.valid?(12.times.inject(1) { |value, _| [ value ] }, "json")).to be(false)
    end

    it "parses form text or explains what was expected" do
      expect(described_class.parse(" 42 ", "number")).to eq(42)
      expect(described_class.parse("-0.5", "number")).to eq(-0.5)
      expect(described_class.parse('{"a":1}', "json")).to eq("a" => 1)
      expect { described_class.parse("abc", "number") }.to raise_error(DomainError::Invalid, /finite number/)
      expect { described_class.parse("{", "json") }.to raise_error(DomainError::Invalid, /JSON object/)
      expect { described_class.parse("yes", "boolean") }.to raise_error(DomainError::Invalid, /true or false/)
    end
  end

  describe Snapshots::Weights do
    it "converts percentages without rounding" do
      expect(described_class.basis_points("12.5")).to eq(1_250)
      expect(described_class.basis_points("0.01")).to eq(1)
      expect(described_class.basis_points("100")).to eq(10_000)
      expect([ "100.01", "12.345", "-1", "abc", "", nil ].map { |text| described_class.basis_points(text) }).to all(be_nil)
      expect([ 1_250, 1, 10_000, 3_333, 0 ].map { |points| described_class.percent(points) }).to eq(%w[12.5 0.01 100 33.33 0])
    end

    it "requires whole basis points that add up to 100% over known variations" do
      expect(described_class.errors({ "on" => 1_000, "off" => 9_000 }, %w[on off])).to be_empty
      expect(described_class.errors({ "on" => 1_000 }, %w[on off])).to include(/add up to 100%/)
      expect(described_class.errors({ "on" => 10.5, "off" => 9_989.5 }, %w[on off])).to include(/whole basis points/)
      expect(described_class.errors({ "on" => -1, "off" => 10_001 }, %w[on off])).to include(/whole basis points/)
      expect(described_class.errors({ "other" => 10_000 }, %w[on off])).to include(/unknown variations/)
      expect(described_class.errors({}, %w[on])).to include(/at least one/)
    end
  end

  describe Snapshots::Checksum do
    it "ignores key order and number formatting but not content" do
      expect(described_class.of({ "a" => 1, "b" => { "c" => 2.0, "d" => 3 } })).to eq(described_class.of({ "b" => { "d" => 3, "c" => 2 }, "a" => 1 }))
      expect(described_class.of({ "a" => [ 1, 2 ] })).not_to eq(described_class.of({ "a" => [ 2, 1 ] }))
    end

    it "survives a round trip through jsonb" do
      workspace = TestWorkspace.new
      flag = workspace.flag(key: "pricing", value_type: "json", variations: [ { key: "a", name: "", value: { "z" => 1e20, "a" => 1.50 } }, { key: "b", name: "", value: { "z" => 1.0e-7 } } ])
      version = workspace.config(flag, "staging").current_version
      expect(described_class.of(FlagVersion.find(version.id).snapshot)).to eq(version.checksum)
    end
  end

  describe Snapshots::ConditionRules do
    def errors(conditions, segments_allowed: true) = described_class.new(conditions, segments_allowed: segments_allowed).errors

    it "accepts every supported operator" do
      valid = [ condition("a", "equals", "x"), condition("a", "in", [ 1, "b" ]), condition("a", "exists", false), condition("a.b-c", "lte", 1.5) ]
      expect(errors(valid)).to be_empty
    end

    it "rejects unsupported operators, shapes and sizes" do
      expect(errors([])).to include(/at least one/)
      expect(errors("eval")).to include(/at least one/)
      expect(errors([ condition("a", "matches_regex", ".*") ])).to include(/unsupported operator/)
      expect(errors([ condition("a", "equals", "") ])).to include(/needs a text/)
      expect(errors([ condition("a", "equals", { "$ne" => 1 }) ])).to include(/needs a text/)
      expect(errors([ condition("a b", "equals", "x") ])).to include(/attribute name/)
      expect(errors([ condition("a", "in", []) ])).to include(/between 1 and 200/)
      expect(errors([ condition("a", "in", Array.new(201, "x")) ])).to include(/between 1 and 200/)
      expect(errors([ condition("a", "gt", "5") ])).to include(/needs a number/)
      expect(errors([ condition("a", "exists", "yes") ])).to include(/true or false/)
      expect(errors(Array.new(11) { condition("a", "equals", "x") })).to include(/at most 10/)
      expect(errors([ condition("a", "equals", "x").merge("extra" => 1) ])).to include(/unexpected fields/)
      expect(errors([ { "type" => "sql", "value" => "1=1" } ])).to include(/unsupported type/)
    end

    it "does not let a segment refer to another segment" do
      pin = { "type" => "segment", "operator" => "in_segment", "segment_key" => "x", "segment_version" => 1, "segment_version_id" => 1 }
      expect(errors([ pin ])).to be_empty
      expect(errors([ pin ], segments_allowed: false)).to include(/another segment/)
    end
  end

  describe Snapshots::Validator do
    let(:workspace) { TestWorkspace.new }
    let(:flag) { workspace.flag }
    let(:snapshot) { workspace.config(flag, "staging").snapshot }

    def errors(changes) = described_class.new(snapshot.merge(changes), flag: flag).errors

    it "accepts what the application creates" do
      expect(errors({})).to be_empty
    end

    it "rejects unknown fields, variations and values" do
      expect(errors("hook" => "http://example.test")).to include(/unexpected fields/)
      expect(errors("variations" => [ { "key" => "on", "value" => false } ])).to include(/do not match this flag/)
      expect(errors("variations" => [ { "key" => "on", "value" => true } ] * 2)).to include(/twice/)
      expect(errors("off_variation" => "nope")).to include(/when the flag is off/)
      expect(errors("default_weights" => { "on" => 5 })).to include(/add up to 100%/)
      expect(errors("salt" => "short")).to include(/salt/)
      expect(errors("enabled" => "true")).to include(/true or false/)
    end

    it "checks rules" do
      good = rule("Staff", condition("plan", "equals", "staff"), { "variation" => "on" })
      expect(errors("rules" => [ good ])).to be_empty
      expect(errors("rules" => [ good, good ])).to include(/its own id/)
      expect(errors("rules" => [ good.merge("name" => " ") ])).to include(/name/)
      expect(errors("rules" => [ good.merge("serve" => { "variation" => "gone" }) ])).to include(/existing variation/)
      expect(errors("rules" => [ good.merge("serve" => { "variation" => "on", "weights" => {} }) ])).to include(/what the rule serves/)
      expect(errors("rules" => Array.new(21) { |n| good.merge("id" => "r#{n}") })).to include(/at most 20/)
    end

    it "only accepts segment versions from the same project" do
      other = TestWorkspace.new.segment
      pinned = ->(segment) { [ rule("Seg", segment_condition(segment), { "variation" => "on" }) ] }
      expect(errors("rules" => pinned.call(workspace.segment))).to be_empty
      expect(errors("rules" => pinned.call(other))).to include(/does not belong to this project/)
    end
  end

  describe Snapshots::Diff do
    let(:before) { TestWorkspace.new.then { |workspace| workspace.config(workspace.flag, "staging").snapshot } }

    it "describes every kind of change and nothing else" do
      expect(described_class.new(before, before.deep_dup)).to be_empty
      added = rule("Staff", condition("plan", "equals", "staff"), { "variation" => "on" })
      after = before.merge("enabled" => true, "default_weights" => { "on" => 1_000, "off" => 9_000 }, "rules" => [ added ], "salt" => "f" * 32)
      entries = described_class.new(before, after).entries
      expect(entries.map(&:label)).to eq([ "Flag", "Default rollout", 'Rule "Staff"', "Rollout salt" ])
      expect(entries[1]).to have_attributes(before: "off", after: "10% on, 90% off", kind: :changed)
      expect(entries[2]).to have_attributes(kind: :added, after: 'Staff: if plan equals "staff", serve on')
    end

    it "notices a pure reorder" do
      a = rule("A", condition("x", "equals", 1), { "variation" => "on" })
      b = rule("B", condition("y", "equals", 1), { "variation" => "off" })
      entries = described_class.new(before.merge("rules" => [ a, b ]), before.merge("rules" => [ b, a ])).entries
      expect(entries).to contain_exactly(have_attributes(label: "Rule order", before: "A, B", after: "B, A"))
    end
  end
end
