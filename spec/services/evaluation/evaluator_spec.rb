require "rails_helper"

RSpec.describe Evaluation::Evaluator do
  let(:base) do
    { "schema" => 1, "enabled" => true, "value_type" => "boolean", "off_variation" => "off", "default_variation" => "off", "default_weights" => nil,
      "salt" => "0" * 32, "rules" => [], "variations" => [ { "key" => "on", "value" => true }, { "key" => "off", "value" => false } ] }
  end

  def decide(changes = {}, context = {}, segments: {}, archived: false)
    evaluator = described_class.new(snapshot: base.merge(changes), segments: segments, project_id: 1, flag_key: "f", environment_key: "production")
    evaluator.call(Evaluation::Context.parse(context), archived: archived)
  end

  def matches?(operator, expected, context)
    decide({ "rules" => [ rule("R", condition("a", operator, expected), { "variation" => "on" }) ] }, context).variation_key == "on"
  end

  it "serves the off variation when disabled, even if a rule matches" do
    decision = decide({ "enabled" => false, "rules" => [ rule("Everyone", condition("targeting_key", "exists", true), { "variation" => "on" }) ] }, { "targeting_key" => "u" })
    expect(decision).to have_attributes(variation_key: "off", value: false, reason: "OFF")
  end

  it "serves the off variation when archived" do
    expect(decide({ "default_variation" => "on" }, {}, archived: true)).to have_attributes(value: false, reason: "OFF")
  end

  it "serves the default when nothing matches" do
    expect(decide({ "default_variation" => "on" })).to have_attributes(value: true, reason: "DEFAULT")
  end

  it "stops at the first matching rule" do
    rules = [ rule("First", condition("plan", "equals", "pro"), { "variation" => "off" }), rule("Second", condition("plan", "equals", "pro"), { "variation" => "on" }) ]
    expect(decide({ "rules" => rules, "default_variation" => "on" }, { "plan" => "pro" })).to have_attributes(variation_key: "off", reason: "TARGET_MATCH", rule_id: "first")
    expect(decide({ "rules" => rules.reverse }, { "plan" => "pro" })).to have_attributes(variation_key: "on", rule_id: "second")
  end

  it "requires every condition of a rule" do
    both = rule("Both", [ condition("plan", "equals", "pro"), condition("country", "equals", "MY") ], { "variation" => "on" })
    expect(decide({ "rules" => [ both ] }, { "plan" => "pro", "country" => "MY" }).value).to be(true)
    expect(decide({ "rules" => [ both ] }, { "plan" => "pro", "country" => "SG" }).value).to be(false)
  end

  it "targets named users through the targeting key" do
    rules = [ rule("Staff", condition("targeting_key", "in", %w[ana ben]), { "variation" => "on" }) ]
    expect(decide({ "rules" => rules }, { "targeting_key" => "ben" })).to have_attributes(value: true, reason: "TARGET_MATCH")
    expect(decide({ "rules" => rules }, { "targeting_key" => "cat" }).value).to be(false)
  end

  describe "operators" do
    it "compares text, numbers and booleans without converting between them" do
      expect(matches?("equals", "5", { "a" => "5" })).to be(true)
      expect(matches?("equals", "5", { "a" => 5 })).to be(false)
      expect(matches?("equals", 5, { "a" => 5.0 })).to be(true)
      expect(matches?("equals", true, { "a" => "true" })).to be(false)
      expect(matches?("not_equals", "x", { "a" => "y" })).to be(true)
    end

    it "handles lists" do
      expect(matches?("in", [ "x", 2 ], { "a" => 2 })).to be(true)
      expect(matches?("in", [ "x", 2 ], { "a" => "2" })).to be(false)
      expect(matches?("not_in", %w[x y], { "a" => "z" })).to be(true)
      expect(matches?("not_in", %w[x y], { "a" => "x" })).to be(false)
    end

    it "handles numeric boundaries and refuses to compare text" do
      expect([ matches?("gt", 5, { "a" => 5 }), matches?("gte", 5, { "a" => 5 }), matches?("lt", 5, { "a" => 5 }), matches?("lte", 5, { "a" => 5 }) ]).to eq([ false, true, false, true ])
      expect(matches?("gt", 5, { "a" => "9" })).to be(false)
    end

    it "fails every comparison on a missing attribute, including the negative ones" do
      { "equals" => "x", "not_equals" => "x", "in" => [ "x" ], "not_in" => [ "x" ], "gt" => 1, "gte" => 1, "lt" => 1, "lte" => 1 }.each do |operator, expected|
        expect(matches?(operator, expected, {})).to be(false), "#{operator} matched a missing attribute"
        expect(matches?(operator, expected, { "a" => nil })).to be(false), "#{operator} matched a null attribute"
      end
    end

    it "checks existence explicitly" do
      expect(matches?("exists", true, { "a" => false })).to be(true)
      expect(matches?("exists", true, {})).to be(false)
      expect(matches?("exists", false, {})).to be(true)
      expect(matches?("exists", false, { "a" => 0 })).to be(false)
    end

    it "raises on an operator that validation should have refused" do
      expect { matches?("system", "ls", { "a" => "x" }) }.to raise_error(ArgumentError)
    end
  end

  describe "segments" do
    let(:pin) { { "type" => "segment", "operator" => "in_segment", "segment_key" => "beta", "segment_version" => 1, "segment_version_id" => 11 } }
    let(:rules) { [ rule("Beta", pin, { "variation" => "on" }) ] }

    it "uses the pinned conditions and reports SEGMENT_MATCH" do
      segments = { 11 => [ condition("plan", "equals", "beta") ] }
      expect(decide({ "rules" => rules }, { "plan" => "beta" }, segments: segments)).to have_attributes(value: true, reason: "SEGMENT_MATCH")
      expect(decide({ "rules" => rules }, { "plan" => "free" }, segments: segments)).to have_attributes(value: false, reason: "DEFAULT")
    end

    it "refuses to guess when a pinned version is missing" do
      expect { decide({ "rules" => rules }, { "plan" => "beta" }) }.to raise_error(KeyError)
    end
  end

  describe "weighted rollout" do
    let(:weights) { { "on" => 10_000, "off" => 0 } }

    it "reports ROLLOUT for weighted defaults and weighted rules" do
      expect(decide({ "default_weights" => weights }, { "targeting_key" => "u" })).to have_attributes(value: true, reason: "ROLLOUT", rule_id: nil)
      weighted = rule("Pro", condition("plan", "equals", "pro"), { "weights" => weights })
      expect(decide({ "rules" => [ weighted ] }, { "targeting_key" => "u", "plan" => "pro" })).to have_attributes(value: true, reason: "ROLLOUT", rule_id: "pro")
    end

    it "serves the default instead of a random variation without a targeting key" do
      [ {}, { "targeting_key" => "" }, { "targeting_key" => nil } ].each do |context|
        expect(decide({ "default_weights" => weights }, context)).to have_attributes(variation_key: "off", reason: "DEFAULT")
      end
    end

    it "gives the same answer every time" do
      half = { "on" => 5_000, "off" => 5_000 }
      answers = Array.new(20) { decide({ "default_weights" => half }, { "targeting_key" => "stable-user" }).variation_key }
      expect(answers.uniq.size).to eq(1)
    end
  end
end
