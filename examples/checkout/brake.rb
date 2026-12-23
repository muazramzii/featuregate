# Plays an app whose new feature is broken, and waits for the automatic brake to
# stop the rollout. The customers and the failures are made up. The flag, the
# reports and the brake are real.
#
#   FEATUREGATE_API_KEY=... ruby examples/checkout/brake.rb [failures in percent]
#
# Needs the background worker, and a rollout of "recommendations" with a brake in
# staging. The demo workspace comes with one.
require_relative "../../sdk/ruby/lib/featuregate-sdk"

FLAG = "recommendations"
BROKEN = Float(ARGV.fetch(0, 20)) / 100
HEALTHY = 0.01
PATIENCE = 180 # seconds

client = FeatureGate::Client.new(
  api_key: ENV.fetch("FEATUREGATE_API_KEY") { abort "Set FEATUREGATE_API_KEY first. bin/rails demo:key prints one." },
  base_url: ENV.fetch("FEATUREGATE_BASE_URL", "http://127.0.0.1:3000"),
  timeout: 3,
  report_interval: 2, # the default of 10 seconds is better outside a demonstration
  logger: Class.new { def warn(message) = puts(message) }.new,
  allow_http: true
)

def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)

variation = ->(number) { client.evaluate(FLAG, default: false, context: { targeting_key: "customer-#{number}" }) }

first = Array.new(40) { |number| variation.call(number).variation_key }.tally
abort "No answer from FeatureGate. Check the address and the key." if first.keys == [ nil ]
abort "Nobody gets \"#{FLAG}\" here. Plan a rollout of it with a brake in staging and run its first step." unless first.key?("on")

puts "#{first['on']} of 40 made-up customers get \"#{FLAG}\". It fails for #{(BROKEN * 100).round(1)}% of them, and for #{(HEALTHY * 100).round}% of everyone else."
puts "Waiting for the brake ..."

counts = Hash.new(0)
lock = Mutex.new
started = last_on = clock
without = 0 # customers in a row who did not get the feature

customers = Array.new(4) do
  Thread.new do
    # Half of the customers are in the rollout, so 50 in a row without it are no accident.
    until without >= 50 || clock - started > PATIENCE
      served = variation.call(rand(10_000))
      if served.variation_key
        failed = rand < (served.value ? BROKEN : HEALTHY)
        client.record(FLAG, served, ok: !failed)
        lock.synchronize do
          counts[[ served.variation_key, failed ]] += 1
          without = served.value ? 0 : without + 1
          last_on = clock if served.value
        end
      end
      sleep 0.15
    end
  end
end
customers.each(&:join)
client.close

%w[on off].each { |key| puts format("  %-3s  %5d worked  %5d failed", key, counts[[ key, false ]], counts[[ key, true ]]) }
abort "The brake did not act within #{PATIENCE} seconds. Is the worker running, and does the rollout have a brake that puts everyone back?" if without < 50

puts "Nobody gets \"#{FLAG}\" any more. The brake stopped the rollout after #{(last_on - started).round} seconds."
