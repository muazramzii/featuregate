module Api
  module V1
    # Bearer-token JSON API. There are no cookies here, so there is no session
    # to forge a request against. The environment always comes from the key.
    class BaseController < ActionController::API
      include Stateless

      class ApiError < StandardError
        attr_reader :code, :status

        def initialize(code, message, status)
          @code = code
          @status = status
          super(message)
        end
      end

      MAX_BODY_BYTES = 256.kilobytes

      before_action :limit_body
      before_action :authenticate_key

      rescue_from ApiError do |error|
        response.set_header("WWW-Authenticate", "Bearer") if error.status == :unauthorized
        render_error(error.code, error.message, error.status)
      end
      rescue_from Evaluation::Context::Invalid do |error|
        render_error("invalid_context", error.message, :unprocessable_content, reason: "INVALID_CONTEXT")
      end
      rescue_from ActionDispatch::Http::Parameters::ParseError do
        render_error("malformed_json", "The request body is not valid JSON.", :bad_request)
      end

      private

      attr_reader :api_key

      def limit_body
        raise ApiError.new("body_too_large", "The request body is larger than #{MAX_BODY_BYTES / 1024} KB.", :content_too_large) if request.content_length.to_i > MAX_BODY_BYTES
      end

      def authenticate_key
        token = request.authorization.to_s[/\ABearer (\S+)\z/i, 1]
        @api_key = ApiKey.authenticate(token)
        raise ApiError.new("invalid_credentials", "Send a valid environment key as a bearer token.", :unauthorized) if api_key.nil?

        api_key.touch_usage!
      end

      def require_scope(name)
        raise ApiError.new("insufficient_scope", "This key does not have the \"#{name}\" scope.", :forbidden) unless api_key.scope?(name)
      end

      # Request bodies are read directly: strong parameters would drop the
      # difference between a missing field and an explicit null.
      def body
        @body ||= begin
          payload = request.request_parameters
          payload = payload.except("_json") if payload.key?("_json")
          payload.to_h
        end
      end

      def require_string(source, name, max: 64)
        value = source[name]
        return value if value.is_a?(String) && value.present? && value.length <= max

        raise ApiError.new("invalid_request", "#{name} must be a non-empty string of at most #{max} characters.", :unprocessable_content)
      end

      def render_error(code, message, status, **extra)
        render json: { error: { code: code, message: message, request_id: request.request_id }, **extra }, status: status
      end
    end
  end
end
