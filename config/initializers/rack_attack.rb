# Counters live in Rails.cache (Solid Cache), so limits are shared by every web
# process instead of being per process.
class Rack::Attack
  class Counters < SimpleDelegator
    def increment(...) = ApplicationRecord.quick_transaction { super }
  end
  cache.store = Counters.new(Rails.cache)

  API_KEY = /\ABearer (fgk_[a-z0-9]{12}_[A-Za-z0-9_-]{43})\z/i

  # Counted by a digest of the whole key. Counting by its public prefix would let
  # anyone who has seen the prefix use up the real key's allowance.
  throttle("api/key", limit: Rails.configuration.x.api_rate_limit, period: 1.minute) do |request|
    token = request.get_header("HTTP_AUTHORIZATION").to_s[API_KEY, 1] if request.path.start_with?("/api/")
    Digest::SHA256.hexdigest(token) if token
  end

  # Requests without a plausible key are cheap to send and never legitimate.
  throttle("api/anonymous", limit: 60, period: 1.minute) do |request|
    request.ip if request.path.start_with?("/api/") && !request.get_header("HTTP_AUTHORIZATION").to_s.match?(API_KEY)
  end

  throttle("sign-in/ip", limit: 20, period: 1.minute) { |request| request.ip if request.post? && request.path == "/sign-in" }
  throttle("sign-in/email", limit: 10, period: 5.minutes) do |request|
    if request.post? && request.path == "/sign-in"
      user = request.params["user"]
      # Visitors of a public demo sign in to the same few accounts.
      shared = user.is_a?(Hash) && Demo.public? && Demo.address?(user["email"])
      Digest::SHA256.hexdigest(user["email"].to_s.strip.downcase) if user.is_a?(Hash) && !shared
    end
  end
  throttle("sign-up/ip", limit: 20, period: 1.hour) { |request| request.ip if request.post? && request.path == "/sign-up" }
  throttle("password/ip", limit: 10, period: 15.minutes) { |request| request.ip if request.post? && request.path == "/password" }
  throttle("invitations/ip", limit: 30, period: 5.minutes) { |request| request.ip if request.path == "/invitation" }

  self.throttled_responder = lambda do |request|
    data = request.env["rack.attack.match_data"]
    retry_after = (data[:period] - (data[:epoch_time] % data[:period])).to_s
    if request.path.start_with?("/api/")
      error = { code: "rate_limited", message: "Too many requests. Retry after #{retry_after} seconds.", request_id: request.env["action_dispatch.request_id"] }
      [ 429, { "content-type" => "application/json", "retry-after" => retry_after }, [ { error: error }.to_json ] ]
    else
      [ 429, { "content-type" => "text/plain; charset=utf-8", "retry-after" => retry_after }, [ "Too many attempts. Wait #{retry_after} seconds and try again.\n" ] ]
    end
  end
end
