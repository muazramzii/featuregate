# Partial matching: "context" keeps evaluation attributes out of the logs, and
# "targeting" and "conditions" do the same for customer identifiers in rules.
Rails.application.config.filter_parameters += [
  :passw, :email, :secret, :token, :_key, :crypt, :salt, :certificate, :otp, :ssn, :cvv, :cvc,
  :context, :targeting, :conditions, :events, :flags, :default
]
