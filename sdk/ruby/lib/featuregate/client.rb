require "json"
require_relative "last_known"
require_relative "reporter"
require_relative "transport"
require_relative "version"

module FeatureGate
  # What an evaluation returned. `source` says where the value came from:
  # :api, :last_known (only with last_known_ttl) or :default.
  Result = Data.define(:value, :variation_key, :reason, :version, :source)

  # Asks FeatureGate for flag values. One client can be shared by all threads.
  #
  # Only the constructor raises. An evaluation always returns a value: the one
  # from the API or, if that fails, the default you passed in.
  class Client
    BATCH_SIZE = 100
    TYPES = {
      boolean: ->(value) { value == true || value == false },
      string: ->(value) { value.is_a?(String) },
      number: ->(value) { value.is_a?(Numeric) },
      json: ->(value) { value.is_a?(Hash) || value.is_a?(Array) },
      any: ->(_) { true }
    }.freeze
    LOG_INTERVAL = 30

    # timeout::        seconds for one evaluation, including its retry
    # retries::        extra attempts after connection problems, 429 and 5xx
    # last_known_ttl:: seconds to keep using the last answer while the API is
    #                  unreachable. Off by default, because it also delays a kill
    #                  switch by up to that long during an outage
    # report_interval:: seconds between two reports of recorded results
    # logger::         anything with a warn method. Keys, contexts and values
    #                  are never logged
    # allow_http::     permits plain http to hosts other than this machine
    def initialize(api_key:, base_url:, timeout: 1.0, retries: 1, last_known_ttl: nil, report_interval: 10, logger: nil, allow_http: false)
      raise ArgumentError, "api_key is missing" if api_key.to_s.strip.empty?

      @transport = Transport.new(api_key: api_key, base_url: base_url, timeout: timeout, retries: retries, allow_http: allow_http)
      @last_known = LastKnown.new(ttl: last_known_ttl) if last_known_ttl
      @reporter = Reporter.new(transport: @transport, interval: report_interval, on_problem: ->(error) { log(error, "results were not reported") })
      @logger = logger
      @logged_at = {}
    end

    def boolean(key, default:, context: {}) = evaluate(key, default: default, context: context, type: :boolean).value
    def string(key, default:, context: {}) = evaluate(key, default: default, context: context, type: :string).value
    def number(key, default:, context: {}) = evaluate(key, default: default, context: context, type: :number).value
    def json(key, default:, context: {}) = evaluate(key, default: default, context: context, type: :json).value

    # The value together with its reason, variation and version.
    def evaluate(key, default:, context: {}, type: :any)
      answer(key, default, context, type) do
        @transport.post("evaluate", { flag_key: key, context: context, default: default })
      end
    end

    # Evaluates many flags for one context. Takes { key => default } and returns
    # { key => Result }.
    def evaluate_all(defaults, context: {})
      defaults.each_slice(BATCH_SIZE).with_object({}) do |slice, results|
        flags = slice.map { |key, default| { flag_key: key, default: default } }
        found, failure = request { @transport.post("evaluate/batch", { flags: flags, context: context }).fetch("results").to_h { |item| [ item.fetch("flag_key"), item ] } }
        slice.each do |key, default|
          results[key] = answer(key, default, context, :any) do
            raise failure if failure

            found.fetch(key.to_s) { raise InvalidResponse, "a flag is missing from the answer" }
          end
        end
      end
    end

    # Counts whether the code behind a flag worked, for the automatic brake of a
    # rollout. `served` is the Result of evaluate, or a variation key. Only counts,
    # and never raises: a background thread sends the totals.
    def record(key, served, ok:)
      variation_key = served.is_a?(Result) ? served.variation_key : served
      # Without an answer from the API, nobody knows which variation this was.
      @reporter.record(key, variation_key, ok) if variation_key
      nil
    end

    # Sends the recorded results now. True if the API took all of them.
    def flush = @reporter.flush

    # Sends the results that are left and closes the connections. Call it before
    # the process ends.
    def close
      @reporter.close
      @transport.close
    end

    def inspect = "#<#{self.class.name} #{@transport.base_url}>"

    private

    def request
      [ yield, nil ]
    rescue StandardError => error
      [ nil, error ]
    end

    def answer(key, default, context, type)
      result = parse(yield, type)
      @last_known&.store(key, context, result)
      result
    rescue StandardError => error
      log(error)
      remembered = @last_known&.fetch(key, context) if error.is_a?(Unavailable)
      return remembered.with(source: :last_known) if remembered && TYPES.fetch(type).call(remembered.value)

      reason = error.is_a?(Refused) && error.reason || "ERROR"
      Result.new(value: default, variation_key: nil, reason: reason, version: nil, source: :default)
    end

    def parse(body, type)
      value, reason = body.fetch("value"), body.fetch("reason")
      raise InvalidResponse, "the reason is not text" unless reason.is_a?(String)
      # An unknown flag has no value of its own: the API sends back our default.
      found = !body["variation_key"].nil?
      raise InvalidResponse, "the flag is not a #{type} flag" if found && !TYPES.fetch(type).call(value)

      Result.new(value: value, variation_key: body["variation_key"], reason: reason, version: body["version"], source: found ? :api : :default)
    end

    # At most one line per kind of problem every 30 seconds, so that an outage
    # does not flood the log.
    def log(error, consequence = "using the fallback value")
      return if @logger.nil?

      kind = "#{consequence} because #{error.is_a?(Error) ? error.message : error.class.name}"
      now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      return if @logged_at[kind] && now - @logged_at[kind] < LOG_INTERVAL

      @logged_at[kind] = now
      @logger.warn("FeatureGate: #{kind}")
    rescue StandardError
      nil # A broken logger must not break an evaluation.
    end
  end
end
