require "active_support/core_ext/integer/time"

Rails.application.configure do
  config.enable_reloading = false
  config.eager_load = true
  config.consider_all_requests_local = false
  config.action_controller.perform_caching = true
  config.public_file_server.headers = { "cache-control" => "public, max-age=#{1.year.to_i}" }

  # TLS normally ends at a proxy. FEATUREGATE_FORCE_SSL=false exists only for
  # trying the production image on localhost.
  force_ssl = ENV.fetch("FEATUREGATE_FORCE_SSL", "true") != "false"
  config.assume_ssl = force_ssl
  config.force_ssl = force_ssl
  config.ssl_options = { redirect: { exclude: ->(request) { request.path.start_with?("/health/") } } }

  config.log_tags = [ :request_id ]
  config.logger = ActiveSupport::TaggedLogging.logger($stdout)
  config.log_level = ENV.fetch("RAILS_LOG_LEVEL", "info")
  config.silence_healthcheck_path = "/health/live"
  config.active_support.report_deprecations = false

  host = ENV.fetch("FEATUREGATE_HOST", "localhost")
  config.hosts = [ host, "127.0.0.1", "localhost" ]
  config.host_authorization = { exclude: ->(request) { request.path.start_with?("/health/") } }
  config.action_mailer.default_url_options = { host: host, protocol: force_ssl ? "https" : "http" }
  config.action_mailer.raise_delivery_errors = true
  if ENV["SMTP_ADDRESS"].present?
    config.action_mailer.delivery_method = :smtp
    config.action_mailer.smtp_settings = {
      address: ENV["SMTP_ADDRESS"], port: ENV.fetch("SMTP_PORT", 587).to_i,
      user_name: ENV["SMTP_USERNAME"], password: ENV["SMTP_PASSWORD"], authentication: :plain, enable_starttls: true
    }.compact
  else
    config.action_mailer.perform_deliveries = false
  end

  config.i18n.fallbacks = true
  config.active_record.dump_schema_after_migration = false
  config.active_record.attributes_for_inspect = [ :id ]
end
