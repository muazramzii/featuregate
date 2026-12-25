Rails.application.config.action_dispatch.default_headers.merge!(
  "X-Frame-Options" => "DENY",
  "Referrer-Policy" => "same-origin",
  "Permissions-Policy" => "camera=(), geolocation=(), microphone=(), payment=()"
)

# Some proxies rewrite pages on the way to the browser. Cloudflare, for example,
# masks email addresses and can add scripts, which would garble member lists and
# run into the content security policy. "no-transform" asks them not to. It is
# added outside the application, so error pages get it as well.
class NoTransform
  def initialize(app)
    @app = app
  end

  def call(env)
    status, headers, body = @app.call(env)
    if headers["content-type"].to_s.start_with?("text/html")
      headers["cache-control"] = [ headers["cache-control"].presence, "no-transform" ].compact.join(", ")
    end
    [ status, headers, body ]
  end
end

Rails.application.config.middleware.insert_before 0, NoTransform
