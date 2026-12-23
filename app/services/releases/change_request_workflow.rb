module Releases
  # Draft -> pending -> approved -> applied, with rejected, cancelled and stale
  # as the other ways out. Each step locks the config first, then the request,
  # in the same order as ConfigWriter.
  class ChangeRequestWorkflow
    def self.propose!(config:, membership:, base_version_id:, reason:, kind: "change", submit: true, source_version: nil)
      Pundit.authorize(membership, config, :propose?)
      FlagConfig.transaction do
        config.lock!
        raise DomainError::StaleVersion if config.current_version_id != base_version_id
        raise DomainError::InvalidState, "Restore this flag before changing its configuration." if config.feature_flag.archived?

        snapshot = yield(config.snapshot.deep_dup)
        Snapshots::Validator.validate!(snapshot, flag: config.feature_flag)
        checksum = Snapshots::Checksum.of(snapshot)
        raise DomainError::InvalidState, "Nothing to propose: this matches the current configuration." if checksum == config.current_version.checksum

        request = config.change_requests.create!(base_version_id: base_version_id, proposed_snapshot: snapshot, proposed_checksum: checksum,
          kind: kind, source_version: source_version, requester: membership.user, reason: reason.to_s.strip, state: submit ? "pending" : "draft",
          submitted_at: submit ? Time.current : nil)
        new(request, membership).send(:audit, submit ? "change_request.submitted" : "change_request.drafted")
        request
      end
    end

    def initialize(request, membership)
      @request = request
      @membership = membership
    end

    def submit!
      transition(:submit?, from: %w[draft], action: "change_request.submitted") do
        @request.update!(state: "pending", submitted_at: Time.current)
      end
    end

    def approve!(note: "")
      transition(:review?, from: %w[pending], action: "change_request.approved", note: note) do
        @request.update!(state: "approved", reviewer: @membership.user, reviewed_at: Time.current, review_note: note.to_s.strip)
      end
    end

    def reject!(note:)
      raise DomainError::Invalid, "Say why you are rejecting this change." if note.blank?

      transition(:review?, from: %w[pending approved], action: "change_request.rejected", note: note) do
        @request.update!(state: "rejected", reviewer: @membership.user, reviewed_at: Time.current, review_note: note.to_s.strip)
      end
    end

    def cancel!
      transition(:cancel?, from: ChangeRequest::OPEN_STATES, action: "change_request.cancelled") do
        @request.update!(state: "cancelled")
      end
    end

    # Commits exactly the reviewed snapshot, or nothing.
    def apply!
      transition(:apply?, from: %w[approved], action: "change_request.applied") do |config|
        raise DomainError::InvalidState, "The stored proposal does not match its checksum, so it cannot be applied." unless @request.intact?

        version = Flags::ConfigWriter.new(config).commit(
          expected_version_id: @request.base_version_id, kind: "approved_change", actor: @membership.user,
          reason: @request.reason, except: @request
        ) { @request.proposed_snapshot }
        @request.update!(state: "applied", applied_version: version, applied_at: Time.current)
      end
    end

    private

    def transition(permission, from:, action:, note: "")
      Pundit.authorize(@membership, @request, permission)
      ChangeRequest.transaction do
        config = @request.flag_config
        config.lock!
        @request.lock!
        raise DomainError::StaleVersion, "This request was based on an older version, so it can no longer be used. Create a new one from the current configuration." if @request.stale?
        raise DomainError::InvalidState, "This request is already #{@request.state}." if from.exclude?(@request.state)

        # Checked again under the lock: the first check ran before it.
        Pundit.authorize(@membership, @request, permission)
        yield config
        audit(action, note: note)
      end
      @request
    end

    def audit(action, note: "")
      config = @request.flag_config
      Audit.record!(organization: config.organization, actor: @membership.user, action: action, resource: @request,
        reason: note.presence || @request.reason, project: config.project, environment: config.environment,
        label: "#{config.feature_flag.key} (#{config.environment.key})",
        after: { "state" => @request.state, "base_version" => @request.base_version.version_number,
                 "changes" => Snapshots::Diff.new(@request.base_version.snapshot, @request.proposed_snapshot).entries.map(&:label),
                 "copied_from" => @request.origin }.compact)
    end
  end
end
