# Measures the evaluation endpoint. Every client process keeps one connection
# open and sends the next request as soon as it has an answer.
#
#   FEATUREGATE_API_KEY=... ruby script/benchmark.rb
#   CLIENTS=8 SECONDS=15 FLAG=new-checkout BASE_URL=http://127.0.0.1:3000
require "json"
require "net/http"

uri = URI("#{ENV.fetch('BASE_URL', 'http://127.0.0.1:3000')}/api/v1/evaluate")
clients = Integer(ENV.fetch("CLIENTS", 4))
seconds = Float(ENV.fetch("SECONDS", 15))
flag = ENV.fetch("FLAG", "checkout-button")
headers = { "Authorization" => "Bearer #{ENV.fetch('FEATUREGATE_API_KEY')}", "Content-Type" => "application/json" }
headers["Host"] = ENV["HOST_HEADER"] if ENV["HOST_HEADER"]
clock = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }

pipes = clients.times.map do |client|
  reader, writer = IO.pipe
  fork do
    reader.close
    latencies = []
    failures = Hash.new(0)
    Net::HTTP.start(uri.host, uri.port) do |http|
      send = lambda do |number|
        body = { flag_key: flag, context: { targeting_key: "customer-#{client}-#{number}", plan: "pro", country: "MY" }, default: "none" }.to_json
        http.post(uri.path, body, headers)
      end
      200.times { |number| send.call(-number) } # warm-up, not counted
      finish = clock.call + seconds
      number = 0
      while (started = clock.call) < finish
        response = send.call(number += 1)
        response.code == "200" ? latencies << ((clock.call - started) * 1000) : failures[response.code] += 1
      end
    end
    writer.write(Marshal.dump([ latencies, failures ]))
    writer.close
    exit!(0)
  end
  writer.close
  reader
end

results = pipes.map { |reader| Marshal.load(reader.read) }
Process.waitall
latencies = results.flat_map(&:first).sort
failures = results.map(&:last).reduce({}) { |sum, item| sum.merge(item) { |_, a, b| a + b } }
abort "No request succeeded: #{failures}" if latencies.empty?

percentile = ->(share) { latencies[(latencies.size * share).ceil - 1].round(1) }
puts format("%2d clients  %6.0f requests/s  p50 %5.1f ms  p95 %5.1f ms  p99 %5.1f ms  max %6.1f ms  %d requests  failed %s",
  clients, latencies.size / seconds, percentile.(0.5), percentile.(0.95), percentile.(0.99), latencies.last, latencies.size, failures.empty? ? "0" : failures.inspect)
