module Flags
  # The only code path that changes what a flag serves. Every caller (direct
  # edits, approved requests, rollout steps, the kill switch and rollbacks) goes
  # through the same locked transaction:
  #
  #   lock config -> compare version -> validate -> append version -> move
  #   pointer -> close work based on the old version -> audit + outbox -> commit
  class ConfigWriter
    # Kinds allowed to touch production. A plain "edit" is not one of them.
    PRODUCTION_KINDS = %w[initial approved_change rollout_step brake kill_switch].freeze

    def initialize(config)
      @config = config
    end

    # Yields a copy of the current snapshot and commits whatever the block
    # returns. actor is nil for scheduled work.
    def commit(expected_version_id:, kind:, actor:, reason:, except: nil)
      raise DomainError::ApprovalRequired if @config.production? && PRODUCTION_KINDS.exclude?(kind)

      FlagConfig.transaction do
        @config.lock!
        raise DomainError::StaleVersion if @config.current_version_id != expected_version_id
        raise DomainError::InvalidState, "Restore this flag before changing its configuration." if @config.feature_flag.archived?

        previous = @config.current_version
        snapshot = yield(previous.snapshot.deep_dup)
        Snapshots::Validator.validate!(snapshot, flag: @config.feature_flag)
        checksum = Snapshots::Checksum.of(snapshot)
        raise DomainError::InvalidState, "Nothing to save: this matches the current configuration." if checksum == previous.checksum

        append(previous, snapshot, checksum, kind: kind, actor: actor, reason: reason).tap do |version|
          close_superseded_work(version, actor: actor, except: except)
          record(previous, version, actor: actor)
        end
      end
    end

    # Version 1, written while the flag itself is being created.
    def self.initialize_config!(config, snapshot:, actor:)
      Snapshots::Validator.validate!(snapshot, flag: config.feature_flag)
      version = config.flag_versions.create!(version_number: 1, snapshot: snapshot, checksum: Snapshots::Checksum.of(snapshot),
        change_kind: "initial", created_by: actor, reason: "Flag created", created_at: Time.current)
      config.update!(current_version: version, enabled: snapshot["enabled"])
    end

    private

    def append(previous, snapshot, checksum, kind:, actor:, reason:)
      version = @config.flag_versions.create!(version_number: previous.version_number + 1, snapshot: snapshot, checksum: checksum,
        change_kind: kind, created_by: actor, reason: reason.to_s, created_at: Time.current)
      @config.update!(current_version: version, enabled: snapshot["enabled"])
      version
    end

    # Requests and plans were reviewed against the previous version. They are
    # closed here, under the same lock, so nobody can approve or run them later.
    def close_superseded_work(version, actor:, except:)
      note = "Superseded by version #{version.version_number}"
      @config.change_requests.open.where.not(id: except.is_a?(ChangeRequest) ? except.id : nil).find_each do |request|
        request.update!(state: "stale")
        audit("change_request.stale", request, actor: actor, reason: note)
      end
      @config.rollout_plans.open.where.not(id: except.is_a?(RolloutPlan) ? except.id : nil).find_each do |plan|
        Releases::RolloutWorkflow.close!(plan, state: version.change_kind == "kill_switch" ? "cancelled" : "stale", note: note, actor: actor)
      end
    end

    def record(previous, version, actor:)
      audit("flag_config.#{version.change_kind}", @config, actor: actor, reason: version.reason,
        before: Snapshots::Describer.audit_summary(previous), after: Snapshots::Describer.audit_summary(version))
      Outbox.publish!(event_type: "flag_config.changed", aggregate_id: @config.id, dedupe_key: OutboxEvent.config_key(version.id),
        payload: { version_number: version.version_number, kind: version.change_kind })
    end

    def audit(action, resource, actor:, reason:, **changes)
      Audit.record!(organization: @config.organization, actor: actor, action: action, resource: resource, reason: reason,
        project: @config.project, environment: @config.environment, label: "#{@config.feature_flag.key} (#{@config.environment.key})", **changes)
    end
  end
end
