require "securerandom"
require_relative "transport"

module FeatureGate
  # Counts how often each variation worked or failed, and sends the totals from a
  # background thread. It starts with the first result, so a client that only
  # evaluates flags has no extra thread.
  class Reporter
    MAX_ENTRIES = 500
    MAX_COUNT = 1_000_000
    TIMEOUT = 5
    # The API counts results when they arrive. After an outage, old ones would be
    # held against whatever is being rolled out by then.
    MAX_AGE = 60

    Report = Data.define(:body, :created_at)

    # on_problem is called with the error if results can't be reported.
    def initialize(transport:, interval:, on_problem:)
      raise ArgumentError, "report_interval must be positive" unless interval.positive?

      @transport = transport
      @interval = interval
      @on_problem = on_problem
      @counts = {}
      @lock = Mutex.new
      @sending = Mutex.new
    end

    def record(flag_key, variation_key, ok)
      @lock.synchronize do
        forget_parent
        counts = @counts[[ flag_key.to_s, variation_key.to_s ]] ||= [ 0, 0 ]
        index = ok ? 0 : 1
        counts[index] += 1 if counts[index] < MAX_COUNT
        @thread = Thread.new { run } unless @thread&.alive?
      end
    end

    # Sends everything that was counted so far. True if the API took all of it.
    def flush = @sending.synchronize { deliver }

    # Sends the rest and stops the thread.
    def close
      @sending.synchronize do
        @thread&.kill
        deliver
      end
    end

    private

    # A forked process has a copy of the counts, but no thread. The parent sends
    # them, so the copy is dropped.
    def forget_parent
      return if @pid == Process.pid

      @pid = Process.pid
      @counts = {}
      @report = nil
    end

    def run
      loop do
        sleep(@interval)
        flush
      end
    end

    # A report that may have arrived is sent again under the same id, which the
    # API counts once.
    def deliver
      @lock.synchronize { forget_parent }
      while @report ||= next_report
        rejected = @transport.post("outcomes", @report.body, timeout: TIMEOUT)["rejected"]
        @report = nil
        @on_problem.call(Error.new("the API doesn't know #{rejected} of the reported flags or variations")) if rejected.is_a?(Integer) && rejected.positive?
      end
      true
    rescue StandardError => error
      @report = nil unless error.is_a?(Unavailable) && now - @report.created_at < MAX_AGE
      @on_problem.call(error)
      false
    end

    def next_report
      entries = @lock.synchronize { @counts.first(MAX_ENTRIES).each { |key, _| @counts.delete(key) } }
      return if entries.empty?

      outcomes = entries.map { |(flag_key, variation_key), (ok, errors)| { flag_key: flag_key, variation_key: variation_key, ok: ok, errors: errors } }
      Report.new(body: { report_id: SecureRandom.uuid, outcomes: outcomes }, created_at: now)
    end

    def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end
end
