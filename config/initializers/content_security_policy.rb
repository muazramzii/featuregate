# Everything is served from this origin. There are no inline styles or inline
# event handlers in the views; the import map is allowed through a nonce.
Rails.application.configure do
  config.content_security_policy do |policy|
    policy.default_src :self
    policy.base_uri :self
    policy.connect_src :self
    policy.font_src :self
    policy.form_action :self
    policy.frame_ancestors :none
    policy.img_src :self, :data
    policy.object_src :none
    policy.script_src :self
    policy.style_src :self
  end

  # Stable for the length of a session because Turbo keeps the first page's
  # policy while it swaps in later pages.
  config.content_security_policy_nonce_generator = ->(request) { request.session[:csp_nonce] ||= SecureRandom.base64(18) }
  config.content_security_policy_nonce_directives = %w[script-src style-src]
end
