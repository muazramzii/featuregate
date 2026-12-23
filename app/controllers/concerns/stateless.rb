# JSON endpoints never set cookies. The HTML content security policy stores its
# nonce in the session, so it is switched off for them.
module Stateless
  extend ActiveSupport::Concern

  included do
    before_action { request.content_security_policy = nil }
  end
end
