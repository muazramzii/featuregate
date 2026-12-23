require "rails_helper"

RSpec.describe Releases::Brake do
  def compare(on, off)
    groups = { "on" => on, "off" => off }.map { |key, (total, errors)| Releases::Brake::Group.new(key: key, ok: total - errors, errors: errors) }
    Releases::Brake::Comparison.new(*groups)
  end

  def worse?(on, off, max_increase: 200, min_outcomes: 100) = compare(on, off).worse?(max_increase: max_increase, min_outcomes: min_outcomes)

  describe described_class::Comparison do
    it "needs enough results from both sides" do
      expect(worse?([ 99, 60 ], [ 5_000, 50 ])).to be(false)
      expect(worse?([ 5_000, 3_000 ], [ 99, 1 ])).to be(false)
      expect(worse?([ 100, 60 ], [ 5_000, 50 ])).to be(true)
    end

    it "lets a difference pass that is within the limit, however certain it is" do
      expect(worse?([ 1_000_000, 29_000 ], [ 1_000_000, 10_000 ])).to be(false)
      expect(worse?([ 1_000_000, 31_000 ], [ 1_000_000, 10_000 ])).to be(true)
      expect(worse?([ 1_000_000, 29_000 ], [ 1_000_000, 10_000 ], max_increase: 100)).to be(true)
    end

    it "lets a difference pass that could be chance" do
      expect(worse?([ 100, 8 ], [ 1_000, 20 ])).to be(false)
      expect(worse?([ 1_000, 80 ], [ 10_000, 200 ])).to be(true)
    end

    it "never stops a variation that is better, equal or perfect" do
      expect(worse?([ 1_000, 10 ], [ 1_000, 500 ])).to be(false)
      expect(worse?([ 1_000, 1_000 ], [ 1_000, 1_000 ])).to be(false)
      expect(worse?([ 1_000, 0 ], [ 1_000, 0 ])).to be(false)
    end

    it "has no opinion without results" do
      expect(compare([ 0, 0 ], [ 0, 0 ])).to have_attributes(smallest: 0, increase: 0.0)
      expect(worse?([ 0, 0 ], [ 0, 0 ], min_outcomes: 20)).to be(false)
    end

    # (0.1 - 0.02) with a pooled rate of 0.03 and 1/200 + 1/1400 between them.
    it "computes the textbook score with a continuity correction" do
      comparison = compare([ 200, 20 ], [ 1_400, 28 ])
      spread = (1 / 200.0) + (1 / 1_400.0)
      expect(comparison.distance).to be_within(1e-9).of((0.08 - (spread / 2)) / Math.sqrt(0.03 * 0.97 * spread))
    end
  end

  it "explains settings that make no sense" do
    expect(brake.problems).to be_empty
    expect(brake(action: "explode").problems).to contain_exactly(/what the brake does/)
    [ nil, 0, 5_001 ].each { |value| expect(brake(max_increase: value).problems).to contain_exactly(/percentage points/) }
    [ nil, 19, 100_001 ].each { |value| expect(brake(min_outcomes: value).problems).to contain_exactly(/between 20 and 100,000/) }
  end

  describe "reading a running rollout" do
    let(:workspace) { TestWorkspace.new }
    let(:config) { workspace.configure(workspace.config(workspace.flag, "production"), enabled: true) }
    let(:noon) { Time.utc(2026, 6, 1, 12) }
    let(:plan) { travel_to(noon + 20.seconds) { rollout_with_brake(config, [ 10 ], [ 50 ], [ 100 ]) } }

    def read(at) = described_class.new(plan).read(now: noon + at)

    it "has nothing to say before the first step" do
      expect(described_class.new(rollout_with_brake(config, [ 10 ], run: 0)).read).to be_nil
    end

    it "counts from the first full minute after the step, and only its own two variations" do
      plan
      report(config, at: noon, on: [ 0, 500 ])
      report(config, at: noon + 1.minute, on: [ 98, 2 ], off: [ 495, 5 ])
      OutcomeBucket.increment!([ { flag_config_id: config.id, bucket_start: noon + 1.minute, variant_key: "gone", ok_count: 0, error_count: 900 } ])
      reading = read(2.minutes)
      expect(reading).to be_clear
      expect(reading.since).to eq(noon + 1.minute)
      expect(reading.sentence).to eq("on failed in 2.0% of 100 results, off failed in 1.0% of 500 results")
    end

    it "waits while either side has too few results" do
      plan
      report(config, at: noon + 1.minute, on: [ 99, 0 ], off: [ 900, 0 ])
      expect(read(2.minutes)).to be_waiting
      report(config, at: noon + 2.minutes, on: [ 1, 0 ])
      expect(read(3.minutes)).to be_clear
    end

    it "notices a failure that starts long after the step" do
      plan
      report(config, at: noon + 10.minutes, on: [ 20_000, 200 ], off: [ 180_000, 1_800 ])
      report(config, at: noon + 10.hours, on: [ 160, 40 ], off: [ 1_782, 18 ])
      reading = read(10.hours + 1.minute)
      expect(reading).to be_worse
      expect(reading.since).to eq(noon + 9.hours + 31.minutes)
      expect(reading.comparison.target).to have_attributes(ok: 160, errors: 40)
    end

    it "starts again with every step and after someone continues" do
      plan
      report(config, at: noon + 5.minutes, on: [ 50, 50 ], off: [ 1_000, 0 ])
      expect(read(6.minutes)).to be_worse
      plan.update!(resumed_at: noon + 7.minutes)
      expect(described_class.new(plan).read(now: noon + 8.minutes)).to be_waiting
    end

    it "keeps what it saw for later" do
      plan
      report(config, at: noon + 5.minutes, on: [ 50, 50 ], off: [ 1_000, 0 ])
      reading = read(6.minutes)
      restored = described_class.reading_from(JSON.parse(JSON.generate(reading.evidence)))
      expect(restored).to have_attributes(status: :worse, comparison: reading.comparison, since: reading.since)
      expect(described_class.reading_from({})).to be_nil
    end
  end
end
