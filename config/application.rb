require_relative "boot"

require "rails"
require "active_model/railtie"
require "active_job/railtie"
require "active_record/railtie"
require "action_controller/railtie"
require "action_mailer/railtie"
require "action_view/railtie"
require "action_cable/engine"

Bundler.require(*Rails.groups)

module FeatureGate
  class Application < Rails::Application
    config.load_defaults 8.1
    config.autoload_lib(ignore: %w[assets tasks])

    config.time_zone = "UTC"
    config.active_record.default_timezone = :utc
    # Triggers and the citext extension cannot be expressed in schema.rb.
    config.active_record.schema_format = :sql

    config.active_job.queue_adapter = :solid_queue
    config.cache_store = :solid_cache_store
    config.generators.system_tests = nil
    config.generators { |generate| generate.test_framework :rspec }

    # Keyed-digest pepper for API secrets. Kept outside the database so that a
    # database leak alone cannot be used to test guessed keys.
    config.x.api_key_pepper = ENV["FEATUREGATE_API_KEY_PEPPER"].presence || begin
      raise KeyError, "FEATUREGATE_API_KEY_PEPPER must be set in production" if Rails.env.production?

      "development-only-pepper"
    end
    # At debug level Action Mailer logs whole messages, and ours carry reset and
    # invitation tokens.
    config.action_mailer.logger = nil

    # Shows the demo accounts and their password to everyone who opens the sign-in
    # page. See the Demo module for what it locks in return.
    config.x.public_demo = ENV["FEATUREGATE_PUBLIC_DEMO"] == "1"
    if config.x.public_demo && Rails.env.production? && ENV["DEMO_PASSWORD"].blank?
      raise KeyError, "DEMO_PASSWORD must be set with FEATUREGATE_PUBLIC_DEMO"
    end

    config.x.api_rate_limit = Integer(ENV.fetch("FEATUREGATE_API_RATE_LIMIT", 6000))

    # Devise finishes setting up Warden when the routes load. Rails loads them
    # lazily outside production, which would leave the first request without
    # sign-in support. This has to come after the hooks that add engine routes.
    initializer "featuregate.load_routes", after: :set_routes_reloader_hook do |app|
      app.routes_reloader.execute_unless_loaded
    end
  end
end
