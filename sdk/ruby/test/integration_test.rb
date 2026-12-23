require "minitest/autorun"
require_relative "../lib/featuregate-sdk"

# Runs against a real FeatureGate server with the demo workspace. Get a staging
# key with bin/rails demo:key and pass it as FEATUREGATE_API_KEY.
class IntegrationTest < Minitest::Test
  def setup
    skip "FEATUREGATE_API_KEY is not set" unless ENV["FEATUREGATE_API_KEY"]
    @client = FeatureGate::Client.new(api_key: ENV["FEATUREGATE_API_KEY"], base_url: ENV.fetch("FEATUREGATE_BASE_URL", "http://127.0.0.1:3000"), timeout: 5, allow_http: true)
    @context = { targeting_key: "customer-42", plan: "beta", app_version: 6 }
  end

  def teardown = @client&.close

  def test_every_value_type
    assert_equal true, @client.boolean("new-checkout", default: false, context: @context)
    assert_includes %w[one-tap green control], @client.string("checkout-button", default: "none", context: @context)
    assert_equal 100, @client.number("free-shipping-from", default: 0, context: @context)
    assert_equal({ "algorithm" => "semantic", "boost" => 1.4 }, @client.json("search-ranking", default: {}, context: @context))
    assert_equal "keyword", @client.json("search-ranking", default: {}, context: { targeting_key: "customer-42" })["algorithm"]
  end

  def test_details_and_problems
    found = @client.evaluate("search-ranking", default: {}, context: @context)
    assert_equal [ "semantic", "SEGMENT_MATCH", :api ], [ found.variation_key, found.reason, found.source ]
    assert_kind_of Integer, found.version
    unknown = @client.evaluate("no-such-flag", default: "mine", context: @context)
    assert_equal [ "mine", "FLAG_NOT_FOUND", :default ], [ unknown.value, unknown.reason, unknown.source ]
    assert_equal "INVALID_CONTEXT", @client.evaluate("new-checkout", default: false, context: { nested: { a: 1 } }).reason
    assert_equal false, @client.boolean("checkout-button", default: false, context: @context)
  end

  def test_the_same_customer_always_gets_the_same_variation
    values = Array.new(5) { @client.string("checkout-button", default: "none", context: @context) }
    assert_equal 1, values.uniq.size
  end

  def test_batch
    results = @client.evaluate_all({ "new-checkout" => false, "maintenance-mode" => true, "no-such-flag" => 7 }, context: @context)
    assert_equal [ true, false, 7 ], results.values.map(&:value)
    assert_equal %w[DEFAULT OFF FLAG_NOT_FOUND], results.values.map(&:reason)
  end

  def test_a_wrong_key_gets_the_default
    stranger = FeatureGate::Client.new(api_key: "fgk_000000000000_wrong", base_url: ENV.fetch("FEATUREGATE_BASE_URL", "http://127.0.0.1:3000"), timeout: 5, allow_http: true)
    assert_equal [ false, "ERROR" ], stranger.evaluate("new-checkout", default: false, context: @context).then { |result| [ result.value, result.reason ] }
  end
end
