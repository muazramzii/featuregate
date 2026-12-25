# Measures the numbers in the case study in README.md against the running demo
# workspace. The kill switch part adds 20 versions to new-checkout in staging,
# so load the demo data again afterwards.
#
#   docker compose exec web bin/rails runner script/case_study.rb
#   docker compose exec web bin/rails db:seed:replant
require "net/http"
require "socket"
require_relative "../sdk/ruby/lib/featuregate-sdk"

abort "This changes the demo workspace, so it only runs in development." unless Rails.env.development?

CUSTOMERS = 10_000
ROUNDS = 10

def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC) * 1000

def median(numbers)
  middle = numbers.sort[((numbers.size - 1) / 2)..(numbers.size / 2)]
  middle.sum.fdiv(middle.size)
end

def config(environment_kind)
  FeatureFlag.find_by!(key: "new-checkout").flag_configs.joins(:environment).find_by!(environments: { kind: environment_kind })
end

# 1. Does anyone lose the feature while a rollout grows?
production = config("production")
groups = [ 10, 50, 100 ].to_h do |percent|
  weights = { "on" => percent * 100, "off" => 10_000 - (percent * 100) }
  having_it = (1..CUSTOMERS).select do |number|
    bucket = Evaluation::Bucketer.bucket(project_id: production.project_id, flag_key: "new-checkout", environment_key: "production",
      salt: production.snapshot["salt"], targeting_key: "customer-#{number}")
    Evaluation::Bucketer.choose(bucket, weights: weights, variations: production.snapshot["variations"]) == "on"
  end
  [ percent, having_it ]
end
puts "Rollout of a feature to #{CUSTOMERS} customers"
groups.each { |percent, customers| puts "  #{percent}% step: #{customers.size} have it" }
puts "  Lost it between two steps: #{groups.values.each_cons(2).sum { |before, after| (before - after).size }}"

# 2. How long until a request gets the off variation after the kill switch?
staging = config("staging")
owner = staging.organization.memberships.owners.first
_, secret = Workspaces::ApiKeys.new(owner).issue!(environment: staging.environment, name: "Case study", scopes: [ "evaluate" ], expires_at: 1.hour.from_now)
http = Net::HTTP.start("127.0.0.1", 3000)
evaluate = lambda do
  body = { flag_key: "new-checkout", context: { targeting_key: "customer-42" }, default: true }.to_json
  JSON.parse(http.post("/api/v1/evaluate", body, "Authorization" => "Bearer #{secret}", "Content-Type" => "application/json").body)
end
times = ROUNDS.times.map do
  abort "new-checkout should be on in staging. Load the demo data again." unless evaluate.call["value"] == true
  start = clock
  Flags::KillSwitch.call(config: staging.reload, membership: owner, reason: "Measured for the case study")
  answer = evaluate.call
  elapsed = clock - start
  abort "The request after the kill switch still got the feature: #{answer}" unless answer.values_at("value", "reason") == [ false, "OFF" ]
  Flags::ConfigWriter.new(staging.reload).commit(expected_version_id: staging.current_version_id, kind: "edit", actor: owner.user, reason: "On again") { |snapshot| snapshot.merge("enabled" => true) }
  elapsed
end
puts "Kill switch, #{ROUNDS} times"
puts "  The next request got the off variation every time"
puts "  From the switch to that answer: median #{median(times).round} ms, slowest #{times.max.round} ms"

# 3. What does an application notice when FeatureGate doesn't answer?
silent = TCPServer.new("127.0.0.1", 0)
puts "FeatureGate unavailable, #{ROUNDS} calls each with the Ruby SDK"
{ "refuses connections" => 1, "accepts, but never answers" => silent.addr[1] }.each do |situation, port|
  waits = ROUNDS.times.map do
    client = FeatureGate::Client.new(api_key: secret, base_url: "http://127.0.0.1:#{port}", logger: nil)
    start = clock
    value = client.boolean("new-checkout", default: false, context: { targeting_key: "customer-42" })
    abort "Expected the default, got #{value.inspect}" unless value == false
    clock - start
  end
  puts "  #{situation}: always the default from the code, after at most #{waits.max.round} ms"
end
