Devise.setup do |config|
  require "devise/orm/active_record"

  config.mailer_sender = ENV.fetch("MAIL_FROM", "FeatureGate <no-reply@featuregate.example>")
  config.parent_mailer = "ApplicationMailer"
  config.case_insensitive_keys = [ :email ]
  config.strip_whitespace_keys = [ :email ]
  config.skip_session_storage = [ :http_auth ]

  # bcrypt ignores everything after 72 bytes, so longer passwords are refused.
  config.stretches = Rails.env.test? ? 1 : 12
  config.password_length = 12..72
  config.email_regexp = /\A[^@\s]+@[^@\s]+\z/
  config.reset_password_within = 2.hours
  config.send_password_change_notification = true

  # Same answer whether or not an account exists.
  config.paranoid = true

  config.lock_strategy = :failed_attempts
  config.unlock_strategy = :time
  config.maximum_attempts = 10
  config.unlock_in = 15.minutes
  config.last_attempt_warning = false

  config.timeout_in = 12.hours
  config.remember_for = 2.weeks
  config.expire_all_remember_me_on_sign_out = true
  config.sign_out_via = :delete
  config.responder.error_status = :unprocessable_content
  config.responder.redirect_status = :see_other
end

# Devise's own controllers use the same signed-out layout as the other account pages.
Rails.application.config.to_prepare do
  [ Devise::SessionsController, Devise::PasswordsController ].each { |controller| controller.layout "auth" }
end

# Devise finishes setting up Warden when the routes load. Rails loads them lazily
# outside production, which would leave the first request without sign-in support.
Rails.application.config.after_initialize { Rails.application.routes_reloader.execute_unless_loaded }
