require "rails_helper"

RSpec.describe Evaluation::Context do
  def error_for(input)
    described_class.parse(input)
    nil
  rescue described_class::Invalid => error
    error.message
  end

  it "accepts flat scalars and exposes the targeting key as an attribute" do
    context = described_class.parse("targeting_key" => "u1", "plan" => "pro", "seats" => 3, "ratio" => 0.5, "trial" => false)
    expect(context.targeting_key).to eq("u1")
    expect(context["targeting_key"]).to eq("u1")
    expect(context["trial"]).to be(false)
  end

  it "treats null as missing" do
    expect(described_class.parse("plan" => nil).key?("plan")).to be(false)
  end

  it "rejects anything that is not a bounded scalar" do
    expect(error_for([])).to include("must be an object")
    expect(error_for("a" => { "b" => 1 })).to include("attribute a")
    expect(error_for("a" => [ 1 ])).to include("attribute a")
    expect(error_for("a" => "x" * 1025)).to include("1024 bytes")
    expect(error_for("a" => "\xff".dup.force_encoding("UTF-8"))).to include("attribute a")
    expect(error_for("bad name!" => 1)).to include("attribute names")
    expect(error_for((1..51).to_h { |n| [ "a#{n}", n ] })).to include("at most 50")
  end

  it "requires the targeting key to be a bounded string" do
    expect(error_for("targeting_key" => 12)).to include("must be a string")
    expect(error_for("targeting_key" => "x" * 257)).to include("256 bytes")
  end

  it "never repeats attribute values in its messages" do
    expect(error_for("email" => "person@example.test" * 100)).not_to include("person@example.test")
  end
end
