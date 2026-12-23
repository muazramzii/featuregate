# Expected failures raised by services. Controllers map each one to an HTTP
# status; anything that is not a DomainError is a bug and surfaces as a 500.
class DomainError < StandardError
  # The record moved on since the caller last read it (HTTP 409).
  class StaleVersion < DomainError
    def initialize(message = "This configuration changed after you opened it. Reload to see the current version, then try again.")
      super
    end
  end

  # The request is well formed but not allowed in the current state (HTTP 422).
  class InvalidState < DomainError; end

  # A production configuration was about to change without going through review.
  class ApprovalRequired < DomainError
    def initialize(message = "Production changes need an approved change request.")
      super
    end
  end

  # One or more field-level problems with user input (HTTP 422).
  class Invalid < DomainError
    attr_reader :messages

    def initialize(messages)
      @messages = Array(messages)
      super(@messages.join(" "))
    end
  end
end
