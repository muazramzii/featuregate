module Flags
  # Turns a flag off right now. It skips review on purpose, so it always needs a
  # reason, and it never fails because someone else edited the flag first.
  module KillSwitch
    module_function

    def call(config:, membership:, reason:)
      Pundit.authorize(membership, config, :kill?)
      raise DomainError::Invalid, "Give a reason. It is recorded in the audit log." if reason.blank?

      FlagConfig.transaction do
        config.lock!
        raise DomainError::InvalidState, "This flag is already off." unless config.enabled?

        ConfigWriter.new(config).commit(expected_version_id: config.current_version_id, kind: "kill_switch",
          actor: membership.user, reason: reason.strip) { |snapshot| snapshot.merge("enabled" => false) }
      end
    end
  end
end
