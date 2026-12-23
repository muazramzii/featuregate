# Data lifetimes. Operational rows expire on a schedule. Audit events are only
# ever removed when an owner explicitly asks for it.
module Retention
  OUTBOX_LIFETIME = 14.days
  # These counts are per minute and only used while a rollout is running.
  OUTCOME_LIFETIME = 30.days

  module_function

  def prune_operational_data(now: Time.current)
    MetricReceipt.where(expires_at: ...now).in_batches(of: 5_000).delete_all
    OutboxEvent.where(processed_at: ...(now - OUTBOX_LIFETIME)).in_batches(of: 5_000).delete_all
    OutcomeBucket.where(bucket_start: ...(now - OUTCOME_LIFETIME)).in_batches(of: 5_000).delete_all
    Organization.find_each do |organization|
      configs = FlagConfig.where(project_id: organization.projects.select(:id))
      EvaluationBucket.where(flag_config_id: configs.select(:id), bucket_start: ...(now - organization.metrics_retention_days.days))
        .in_batches(of: 5_000).delete_all
    end
  end

  # The database trigger refuses audit deletes unless this transaction-local
  # setting is on. The purge leaves its own audit event behind.
  def purge_audit!(organization:, membership:, now: Time.current)
    Pundit.authorize(membership, organization, :purge_audit?)
    cutoff = now - organization.audit_retention_days.days
    AuditEvent.transaction do
      AuditEvent.connection.execute("SET LOCAL featuregate.allow_audit_purge = 'on'")
      removed = AuditEvent.where(organization_id: organization.id, created_at: ...cutoff).delete_all
      AuditEvent.connection.execute("SET LOCAL featuregate.allow_audit_purge = 'off'")
      Audit.record!(organization: organization, actor: membership.user, action: "audit.purged", resource: organization,
        after: { "removed" => removed, "older_than" => cutoff.iso8601 })
      removed
    end
  end
end
