require "rails_helper"

RSpec.describe Evaluation::Bucketer do
  let(:boolean) { [ { "key" => "off", "value" => false }, { "key" => "on", "value" => true } ] }
  let(:identity) { { project_id: 7, flag_key: "new-checkout", environment_key: "production", salt: "a" * 32 } }

  JSON.parse(File.read(File.expand_path("../../fixtures/bucketing_vectors.json", __dir__))).each_with_index do |vector, index|
    it "matches the independent implementation for vector #{index + 1}" do
      expect(described_class.bucket(**vector["input"].symbolize_keys)).to eq(vector["bucket"])
    end
  end

  it "keeps field boundaries, so shifting characters between fields changes the input" do
    one = described_class.bucket(**identity, flag_key: "ab", environment_key: "c", targeting_key: "user")
    two = described_class.bucket(**identity, flag_key: "a", environment_key: "bc", targeting_key: "user")
    expect(one).not_to eq(two)
  end

  it "uses half-open intervals" do
    weights = { "on" => 1_000, "off" => 9_000 }
    chosen = [ 0, 999, 1_000, 9_999 ].map { |bucket| described_class.choose(bucket, weights: weights, variations: boolean) }
    expect(chosen).to eq(%w[on on off off])
  end

  it "serves nobody at 0% and everybody at 100%" do
    none = (0..9_999).step(37).map { |bucket| described_class.choose(bucket, weights: { "on" => 0, "off" => 10_000 }, variations: boolean) }
    all = (0..9_999).step(37).map { |bucket| described_class.choose(bucket, weights: { "on" => 10_000, "off" => 0 }, variations: boolean) }
    expect(none.uniq).to eq([ "off" ])
    expect(all.uniq).to eq([ "on" ])
  end

  it "keeps everyone who was in at 10% when a boolean rollout grows to 50%" do
    buckets = Array.new(2_000) { |n| described_class.bucket(**identity, targeting_key: "user-#{n}") }
    included = lambda do |points|
      buckets.each_index.select { |i| described_class.choose(buckets[i], weights: { "on" => points, "off" => 10_000 - points }, variations: boolean) == "on" }
    end
    expect(included.call(1_000) - included.call(5_000)).to be_empty
    expect(included.call(1_000).size).to be_within(60).of(200)
    expect(included.call(5_000).size).to be_within(100).of(1_000)
  end

  it "follows the listed order for multivariate flags" do
    variations = %w[a b c].map { |key| { "key" => key, "value" => key } }
    weights = { "c" => 5_000, "a" => 2_500, "b" => 2_500 }
    expect([ 0, 2_499, 2_500, 4_999, 5_000, 9_999 ].map { |bucket| described_class.choose(bucket, weights: weights, variations: variations) }).to eq(%w[a a b b c c])
  end
end
