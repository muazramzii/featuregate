require "minitest/autorun"
require "socket"
require "stringio"
require "logger"
require_relative "../lib/featuregate-sdk"

# A real HTTP server on a free port that gives prepared answers in order.
class AnswerServer
  attr_reader :requests, :url

  def initialize(*answers)
    @answers = answers
    @requests = []
    @socket = TCPServer.new("127.0.0.1", 0)
    @url = "http://127.0.0.1:#{@socket.addr[1]}"
    @thread = Thread.new { loop { Thread.new(@socket.accept) { |client| serve(client) } } }
    @thread.report_on_exception = false
  end

  def stop
    @thread.kill
    @socket.close
  end

  private

  def serve(client)
    while (line = client.gets)
      headers = {}
      while (header = client.gets) && header != "\r\n"
        name, value = header.chomp.split(": ", 2)
        headers[name.downcase] = value
      end
      body = client.read(headers["content-length"].to_i)
      @requests << { line: line.chomp, headers: headers, body: JSON.parse(body) }
      answer = @answers.size > 1 ? @answers.shift : @answers.first
      next client.close if answer == :hang_up

      sleep(answer["delay"]) if answer["delay"]
      text = answer["raw"] || JSON.generate(answer["body"])
      extra = answer.fetch("headers", {}).map { |name, value| "#{name}: #{value}\r\n" }.join
      client.write("HTTP/1.1 #{answer['status']} X\r\nContent-Type: application/json\r\nContent-Length: #{text.bytesize}\r\n#{extra}\r\n")
      answer["trickle"] ? text.each_char { |char| client.write(char); sleep(answer["trickle"]) } : client.write(text)
    end
  rescue Errno::EPIPE, Errno::ECONNRESET, IOError
    nil
  end
end

class ClientTest < Minitest::Test
  CONTRACT = JSON.parse(File.read(File.expand_path("../../contract/cases.json", __dir__)))
  KEY = "fgk_test_not-a-real-key"
  ON = { "status" => 200, "body" => { "value" => true, "variation_key" => "on", "reason" => "DEFAULT", "version" => 1 } }.freeze
  DOWN = { "status" => 503, "body" => {} }.freeze

  def with_server(*answers, **options)
    server = AnswerServer.new(*answers)
    client = FeatureGate::Client.new(api_key: KEY, base_url: server.url, **options)
    yield client, server
  ensure
    client&.close
    server&.stop
  end

  CONTRACT["cases"].each do |example|
    define_method("test_contract: #{example['name']}") do
      with_server(*example["answers"]) do |client, server|
        result = client.evaluate("new-checkout", default: example["default"], context: CONTRACT["request"]["context"], type: example["method"].to_sym)
        expected = example["expect"]
        actual = { "value" => result.value, "variation_key" => result.variation_key, "reason" => result.reason, "version" => result.version, "source" => result.source.to_s, "requests" => server.requests.size }
        assert_equal expected, actual
      end
      with_server(*example["answers"]) { |client, _| assert_equal example["expect"]["value"], client.public_send(example["method"], "new-checkout", default: example["default"]) }
    end
  end

  def test_sends_the_documented_request
    with_server(ON) do |client, server|
      client.boolean("new-checkout", default: false, context: { targeting_key: "demo-123", plan: "pro" })
      request = server.requests.first
      assert_equal "POST /api/v1/evaluate HTTP/1.1", request[:line]
      assert_equal "Bearer #{KEY}", request[:headers]["authorization"]
      assert_equal "application/json", request[:headers]["content-type"]
      assert_equal CONTRACT["request"], request[:body]
    end
  end

  def test_the_timeout_covers_the_retry
    with_server(ON.merge("delay" => 2), timeout: 0.3) do |client, server|
      elapsed = measure { assert_equal false, client.boolean("new-checkout", default: false) }
      assert_in_delta 0.3, elapsed, 0.2
      assert_equal 1, server.requests.size
    end
  end

  def test_an_answer_that_trickles_in_is_cut_off
    with_server(ON.merge("trickle" => 0.05), timeout: 0.3) do |client, _|
      elapsed = measure { assert_equal false, client.boolean("new-checkout", default: false) }
      assert_operator elapsed, :<, 0.6
    end
  end

  def test_retries_a_dropped_connection
    with_server(:hang_up, ON) { |client, server| assert client.boolean("new-checkout", default: false); assert_equal 2, server.requests.size }
  end

  def test_falls_back_when_nothing_listens
    server = AnswerServer.new(ON)
    server.stop
    client = FeatureGate::Client.new(api_key: KEY, base_url: server.url)
    assert_equal "ERROR", client.evaluate("new-checkout", default: false).reason
  end

  def test_never_raises_for_values_that_are_not_json
    with_server(ON) do |client, _|
      assert_equal false, client.boolean("new-checkout", default: false, context: { score: Float::NAN })
      assert_equal false, client.boolean("new-checkout", default: false, context: { name: "\xFF" })
      assert_equal false, client.boolean("new-checkout", default: false, context: nil).then { |value| value && false }
    end
  end

  def test_batches_in_groups_of_100_and_fills_in_defaults
    results = Array.new(100) { |index| { "flag_key" => "flag-#{index}", "value" => index, "variation_key" => "v", "reason" => "DEFAULT", "version" => 1 } }
    with_server({ "status" => 200, "body" => { "results" => results } }, DOWN) do |client, server|
      answers = client.evaluate_all((0...101).to_h { |index| [ "flag-#{index}", -1 ] }, context: { plan: "pro" })
      assert_equal 101, answers.size
      assert_equal 42, answers["flag-42"].value
      assert_equal [ -1, "ERROR", :default ], [ answers["flag-100"].value, answers["flag-100"].reason, answers["flag-100"].source ]
      assert_equal [ 100, 1, 1 ], server.requests.map { |request| request[:body]["flags"].size }
      assert_equal({ "plan" => "pro" }, server.requests.first[:body]["context"])
    end
  end

  def test_the_last_known_value_is_off_by_default
    with_server(ON, DOWN) do |client, _|
      assert client.boolean("new-checkout", default: false)
      refute client.boolean("new-checkout", default: false)
    end
  end

  def test_the_last_known_value_is_limited_to_its_context_and_time
    with_server(ON, DOWN, last_known_ttl: 0.4) do |client, _|
      client.boolean("new-checkout", default: false, context: { plan: "pro", country: "MY" })
      again = client.evaluate("new-checkout", default: false, context: { "country" => "MY", "plan" => "pro" })
      assert_equal [ true, :last_known ], [ again.value, again.source ]
      refute client.boolean("new-checkout", default: false, context: { plan: "free" })
      sleep 0.45
      refute client.boolean("new-checkout", default: false, context: { plan: "pro", country: "MY" })
    end
  end

  def test_a_refused_key_does_not_get_last_known_values
    with_server(ON, { "status" => 401, "body" => {} }, last_known_ttl: 60) do |client, _|
      assert client.boolean("new-checkout", default: false)
      refute client.boolean("new-checkout", default: false)
    end
  end

  def test_logs_a_problem_once_and_without_secrets
    log = StringIO.new
    with_server(DOWN, logger: Logger.new(log), retries: 0) do |client, _|
      3.times { client.boolean("new-checkout", default: false, context: { targeting_key: "customer-7", email: "a@b.example" }) }
      assert_equal 1, log.string.lines.size
      assert_match(/503/, log.string)
      refute_match(/customer-7|a@b\.example|#{KEY}/, log.string)
      refute_includes client.inspect, KEY
    end
  end

  def test_refuses_unsafe_settings
    [ { base_url: "http://flags.example.com" }, { base_url: "ftp://localhost" }, { base_url: "nonsense" }, { base_url: "https://user:pass@flags.example.com" }, { api_key: " " }, { timeout: 0 } ].each do |options|
      assert_raises(ArgumentError, options.inspect) { FeatureGate::Client.new(api_key: KEY, base_url: "https://flags.example.com", **options) }
    end
    assert FeatureGate::Client.new(api_key: KEY, base_url: "http://web:3000", allow_http: true)
  end

  def test_can_be_shared_by_threads
    with_server(ON) do |client, server|
      values = Array.new(8) { Thread.new { Array.new(20) { client.boolean("new-checkout", default: false) } } }.flat_map(&:value)
      assert_equal [ true ], values.uniq
      assert_equal 160, server.requests.size
    end
  end

  private

  def measure
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    yield
    Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
  end
end
