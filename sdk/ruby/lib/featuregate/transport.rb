require "json"
require "net/http"
require "openssl"
require "uri"
require_relative "version"

module FeatureGate
  class Error < StandardError; end

  # The API could not be asked, or could not answer.
  class Unavailable < Error; end

  # The API answered, but not with what was asked for.
  class InvalidResponse < Error; end

  # The API turned the request down. Trying again would not help.
  class Refused < Error
    attr_reader :reason

    def initialize(message, reason: nil)
      super(message)
      @reason = reason
    end
  end

  # Sends one JSON request within a time budget that includes the retries.
  class Transport
    LOCAL_HOSTS = %w[localhost 127.0.0.1 ::1 [::1]].freeze
    MAX_RESPONSE_BYTES = 5 * 1024 * 1024
    NETWORK_ERRORS = [ SystemCallError, SocketError, IOError, Timeout::Error, OpenSSL::SSL::SSLError, Net::HTTPBadResponse, Net::ProtocolError ].freeze

    attr_reader :base_url

    def initialize(api_key:, base_url:, timeout:, retries:, allow_http:)
      @uri = URI.parse(base_url.to_s)
      raise ArgumentError, "base_url must be an http or https URL" unless @uri.is_a?(URI::HTTP) && @uri.host
      raise ArgumentError, "base_url must not contain a user name, a password or a query" if @uri.userinfo || @uri.query
      unless @uri.is_a?(URI::HTTPS) || LOCAL_HOSTS.include?(@uri.host) || allow_http
        raise ArgumentError, "base_url must use https, or the API key would be sent unencrypted"
      end
      raise ArgumentError, "timeout must be positive" unless timeout.positive?

      @base_url = base_url.to_s.chomp("/")
      @api_key = api_key
      @timeout = timeout
      @retries = retries
      @lock = Mutex.new
    end

    def post(path, body, timeout: @timeout)
      payload = JSON.generate(body)
      deadline = now + timeout
      attempt = 0
      begin
        attempt += 1
        send_once(path, payload, deadline)
      rescue Unavailable => error
        pause = error.is_a?(Busy) ? error.pause : rand(0.02..0.08)
        raise if attempt > @retries || pause.nil? || now + pause >= deadline

        sleep(pause)
        retry
      end
    end

    def close
      @lock.synchronize { idle.shift(idle.size) }.each(&:finish)
    end

    private

    # A 429 or 5xx answer. `pause` is how long to wait before a retry, or nil
    # when the API asks for more patience than an evaluation has.
    class Busy < Unavailable
      attr_reader :pause

      def initialize(status, retry_after)
        super("the API answered #{status}")
        @pause = retry_after ? (Float(retry_after, exception: false) || nil) : rand(0.02..0.08)
      end
    end
    private_constant :Busy

    def send_once(path, payload, deadline)
      connection = checkout(deadline)
      request = Net::HTTP::Post.new("#{@uri.path.chomp('/')}/api/v1/#{path}", "Authorization" => "Bearer #{@api_key}", "Content-Type" => "application/json",
        "Accept" => "application/json", "User-Agent" => "featuregate-ruby/#{SDK_VERSION}")
      response, body = nil
      connection.request(request, payload) { |answer| response, body = answer, read(answer, connection, deadline) }
      checkin(connection)
      interpret(response, body)
    rescue *NETWORK_ERRORS => error
      connection&.finish if connection&.started?
      raise Unavailable, error.is_a?(Timeout::Error) ? "the API did not answer in time" : "the API can't be reached (#{error.class.name})"
    end

    # Net::HTTP limits each read, not the whole answer, so a slow trickle has to
    # be stopped here.
    def read(response, connection, deadline)
      body = +""
      response.read_body do |chunk|
        body << chunk
        raise Net::ReadTimeout if now >= deadline
        raise IOError, "the answer is too large" if body.bytesize > MAX_RESPONSE_BYTES

        connection.read_timeout = [ deadline - now, 0.001 ].max
      end
      body
    end

    def interpret(response, body)
      status = response.code.to_i
      raise Busy.new(status, response["Retry-After"]) if status == 429 || status >= 500

      parsed = begin
        JSON.parse(body)
      rescue JSON::ParserError
        nil
      end
      unless [ 200, 202 ].include?(status)
        reason = parsed["reason"] if parsed.is_a?(Hash) && parsed["reason"].is_a?(String)
        raise Refused.new("the API answered #{status}", reason: reason)
      end
      raise InvalidResponse, "the answer is not a JSON object" unless parsed.is_a?(Hash)

      parsed
    end

    def checkout(deadline)
      connection = @lock.synchronize { idle.pop } || Net::HTTP.new(@uri.hostname, @uri.port).tap do |http|
        http.use_ssl = @uri.is_a?(URI::HTTPS)
        http.max_retries = 0
        http.keep_alive_timeout = 5
      end
      connection.open_timeout = connection.write_timeout = connection.read_timeout = [ deadline - now, 0.001 ].max
      connection.start unless connection.started?
      connection.read_timeout = [ deadline - now, 0.001 ].max
      connection
    end

    def checkin(connection)
      @lock.synchronize { idle.push(connection) } if connection.started?
    end

    # Two processes must not talk on the same connection, so a forked process
    # opens its own.
    def idle
      @idle, @pid = [], Process.pid if @pid != Process.pid
      @idle
    end

    def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end
end
