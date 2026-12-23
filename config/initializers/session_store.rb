Rails.application.config.session_store :cookie_store, key: "_featuregate_session", httponly: true, same_site: :lax,
  secure: Rails.env.production? && ENV.fetch("FEATUREGATE_FORCE_SSL", "true") != "false"
