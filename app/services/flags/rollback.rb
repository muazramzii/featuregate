module Flags
  # Copies an earlier configuration into a new version. History is never
  # rewritten, and production rollbacks go through review like other changes.
  module Rollback
    module_function

    def call(config:, membership:, target:, base_version_id:, reason:)
      raise ArgumentError, "version belongs to another configuration" if target.flag_config_id != config.id
      raise DomainError::InvalidState, "That is already the current version." if target.id == config.current_version_id

      note = "Roll back to version #{target.version_number}"
      note = "#{note}: #{reason.strip}" if reason.present?

      if config.production?
        Releases::ChangeRequestWorkflow.propose!(config: config, membership: membership, base_version_id: base_version_id,
          reason: note, kind: "rollback") { target.snapshot }
      else
        Pundit.authorize(membership, config, :edit?)
        ConfigWriter.new(config).commit(expected_version_id: base_version_id, kind: "rollback", actor: membership.user, reason: note) { target.snapshot }
      end
    end
  end
end
