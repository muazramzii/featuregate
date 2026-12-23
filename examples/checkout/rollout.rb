# Shows how a flag splits customers, using the Ruby SDK.
#
#   FEATUREGATE_API_KEY=... ruby examples/checkout/rollout.rb [customers]
require_relative "../../sdk/ruby/lib/featuregate-sdk"

customers = Integer(ARGV.fetch(0, 200))
client = FeatureGate::Client.new(
  api_key: ENV.fetch("FEATUREGATE_API_KEY") { abort "Set FEATUREGATE_API_KEY first. bin/rails demo:key prints one." },
  base_url: ENV.fetch("FEATUREGATE_BASE_URL", "http://127.0.0.1:3000"),
  timeout: 3, # a development server can take longer than the default of one second
  allow_http: true
)

# One client can be shared by several threads.
waiting = customers.times.to_a
answers = Array.new(3) do
  Thread.new do
    found = []
    while (number = waiting.shift)
      found << client.evaluate_all({ "new-checkout" => false, "checkout-button" => "control" }, context: { targeting_key: "customer-#{number}" })
    end
    found
  end
end.flat_map(&:value)

puts "#{customers} customers"
answers.first&.each_key do |key|
  puts key
  answers.map { |results| results[key].value }.tally.sort_by { |_, count| -count }.each do |value, count|
    puts format("  %-10s %5d  %5.1f%%", value, count, 100.0 * count / customers)
  end
end
defaults = answers.flat_map(&:values).count { |result| result.source == :default }
puts "#{defaults} answers were local defaults, because the server or the flag could not be reached." if defaults.positive?
