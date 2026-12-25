# The limits for sign-in, sign-up and password reset count requests per visitor,
# so they need the visitor's address and not the proxy's.

# Rack would believe a "Forwarded" header first. Most proxies set X-Forwarded-For
# and pass "Forwarded" on as the visitor sent it, so anyone could pretend to be
# someone else with each request.
Rack::Request.forwarded_priority = [ :x_forwarded ]

# Some hosting platforms connect from an address that doesn't look like a proxy
# and name the visitor in a header of their own. FEATUREGATE_CLIENT_IP_HEADER is
# the name of that header. Set it only if the platform always replaces it, and
# nobody can reach the application without going through the platform.
class ClientAddress
  def initialize(app, header:)
    @app = app
    @key = "HTTP_#{header.upcase.tr('-', '_')}"
  end

  def call(env)
    if (address = parse(env[@key]))
      env["REMOTE_ADDR"] = address
      env.delete("HTTP_X_FORWARDED_FOR")
    end
    @app.call(env)
  end

  private

  def parse(value)
    IPAddr.new(value.strip).to_s if value.present? && value.exclude?("/")
  rescue IPAddr::Error
    nil
  end
end

if (header = ENV["FEATUREGATE_CLIENT_IP_HEADER"].presence)
  Rails.application.config.middleware.insert_before 0, ClientAddress, header: header
end
