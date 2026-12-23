Rails.application.config.action_dispatch.default_headers.merge!(
  "X-Frame-Options" => "DENY",
  "Referrer-Policy" => "same-origin",
  "Permissions-Policy" => "camera=(), geolocation=(), microphone=(), payment=()"
)
