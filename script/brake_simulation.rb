# Measures the automatic brake with made-up traffic: how often it stops a healthy
# rollout by accident, and how fast it stops a broken one. Uses the real rule and
# no database. Takes one to two minutes.
#
#   bin/rails runner script/brake_simulation.rb
require "etc"

LIMITS = { max_increase: 200, min_outcomes: 100 }.freeze # the defaults: 2 points, 100 results
CHECKS_PER_HOUR = 120
WINDOW = Releases::Brake::RECENT.to_i / 30
TRAFFIC = [ [ 2, 18 ], [ 10, 90 ], [ 50, 50 ], [ 100, 900 ] ].freeze # results per check: rollout, everyone else

def poisson(random, mean)
  return [ (mean + (Math.sqrt(-2 * Math.log(1 - random.rand)) * Math.cos(2 * Math::PI * random.rand) * Math.sqrt(mean))).round, 0 ].max if mean > 30

  limit = Math.exp(-mean)
  count = -1
  product = 1.0
  while product > limit
    product *= random.rand
    count += 1
  end
  count
end

# Minutes until the brake stops the rollout, or nil if it never does.
def minutes_to_stop(random, traffic, rates, hours)
  means = traffic.zip(rates).flat_map { |results, rate| [ results * (1 - rate), results * rate ] }
  whole = [ 0, 0, 0, 0 ]
  recent = [ 0, 0, 0, 0 ]
  checks = []
  (1..(hours * CHECKS_PER_HOUR)).each do |number|
    checks << means.map { |mean| poisson(random, mean) }
    old = checks[-WINDOW - 1] || [ 0, 0, 0, 0 ]
    4.times { |index| whole[index] += checks.last[index]; recent[index] += checks.last[index] - old[index] }
    stopped = [ recent, whole ].any? do |sums|
      groups = sums.each_slice(2).map { |ok, errors| Releases::Brake::Group.new(key: "", ok: ok, errors: errors) }
      Releases::Brake::Comparison.new(*groups).worse?(**LIMITS)
    end
    return number / 2.0 if stopped
  end
  nil
end

healthy = [ 0.01, 0.05, 0.2 ].product(TRAFFIC).map { |rate, traffic| [ traffic, [ rate, rate ], 24, 200 ] }
broken = [ 0.05, 0.1, 0.2 ].product(TRAFFIC.first(3)).map { |rate, traffic| [ traffic, [ rate, 0.01 ], 2, 200 ] }
scenarios = healthy + broken
workers = Etc.nprocessors.clamp(1, 7)
pipes = Array.new(workers) do |worker|
  reader, writer = IO.pipe
  fork do
    random = Random.new(worker)
    results = scenarios.map { |traffic, rates, hours, runs| Array.new((runs / workers.to_f).ceil) { minutes_to_stop(random, traffic, rates, hours) } }
    writer.write(Marshal.dump(results))
    writer.close
    exit!
  end
  writer.close
  reader
end
results = pipes.map { |reader| Marshal.load(reader.read) }.transpose.map(&:flatten)
Process.waitall

puts "Healthy: both variations fail equally often. Share of rollouts stopped by accident during a 24-hour step"
scenarios.zip(results).each_with_index do |((traffic, rates, _, _), minutes), index|
  puts "\nBroken: the other variation fails 1% of the time. Share stopped within 2 hours, and minutes until then" if index == healthy.size
  stopped = minutes.compact.sort
  line = format("  fails %4.1f%%, %3d + %3d results per 30 s: %5.1f%% of %d", rates.first * 100, *traffic, 100.0 * stopped.size / minutes.size, minutes.size)
  line += format(", median %.1f min, 95%% within %.1f min", stopped[stopped.size / 2], stopped[(stopped.size * 0.95).floor.clamp(0, stopped.size - 1)]) if index >= healthy.size && stopped.any?
  puts line
end
