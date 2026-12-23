class ApplicationMailer < ActionMailer::Base
  default from: -> { ENV.fetch("MAIL_FROM", "FeatureGate <no-reply@featuregate.example>") }
  layout "mailer"
end
