# Database

PostgreSQL 17. The schema is kept as SQL in `db/structure.sql`, because triggers, composite foreign keys and check constraints don't fit into Rails' Ruby format. All times are stored in UTC, and all primary keys are `bigint`.

An id in a URL never grants access. Every lookup starts from the signed-in person's workspace or from the environment of the API key.

## Tables

Every table has an `id`. "Times" means `created_at` and `updated_at`.

### People and workspaces

| Table | Columns | Rules |
| --- | --- | --- |
| `users` | `name`, `email` (case-insensitive), `encrypted_password`, reset and lock fields, `theme`, times | Email unique. Theme is `system`, `light` or `dark`. |
| `organizations` | `name`, `slug`, `settings` JSONB, times | Slug unique and never changes. Settings hold the retention periods. |
| `memberships` | `organization_id`, `user_id`, `role`, times | One per person and organization. Role is one of six. |
| `invitations` | `organization_id`, `inviter_id`, `email`, `role`, `token_digest`, `expires_at`, `accepted_at`, `revoked_at`, times | One open invitation per address. Can't be both accepted and revoked. Only a digest of the link is stored. |

### Flags

| Table | Columns | Rules |
| --- | --- | --- |
| `projects` | `organization_id`, `name`, `key`, `description`, `archived_at`, times | Key unique in the organization |
| `environments` | `project_id`, `key`, `name`, `kind`, `production`, `position`, times | Key unique in the project. `production` always agrees with `kind`. |
| `feature_flags` | `project_id`, `owner_id`, `key`, `name`, `description`, `value_type`, `lifecycle`, `tags`, `archived_at`, times | Key unique in the project. Archived flags have an archive time and others don't. |
| `flag_variations` | `feature_flag_id`, `key`, `name`, `value` JSONB, `position`, `archived_at`, times | Key unique in the flag. Key and value can't be changed. |
| `flag_configs` | `project_id`, `feature_flag_id`, `environment_id`, `enabled`, `current_version_id`, `lock_version`, times | One per flag and environment. Flag and environment belong to the same project. |
| `flag_versions` | `flag_config_id`, `version_number`, `snapshot` JSONB, `checksum`, `change_kind`, `reason`, `created_by_id`, `created_at` | Number unique in the configuration. Append-only. |
| `segments` | `project_id`, `key`, `name`, `description`, `archived_at`, times | Key unique in the project |
| `segment_versions` | `segment_id`, `version_number`, `conditions` JSONB, `created_by_id`, `created_at` | Number unique in the segment. Append-only. |

### Releases

| Table | Columns | Rules |
| --- | --- | --- |
| `change_requests` | `flag_config_id`, `base_version_id`, `proposed_snapshot` JSONB, `proposed_checksum`, `kind`, `source_version_id`, `state`, `requester_id`, `reviewer_id`, `reason`, `review_note`, `submitted_at`, `reviewed_at`, `applied_at`, `applied_version_id`, times | Reviewer differs from requester. Reviewed states have a reviewer. The proposal is frozen once submitted. Base and applied version belong to the same configuration. A copy, and only a copy, names the version it was taken from. |
| `rollout_plans` | `flag_config_id`, `expected_version_id`, `target_variation`, `state`, `created_by_id`, `reviewer_id`, `reason`, `stop_reason`, `brake_action`, `brake_max_increase`, `brake_min_outcomes`, `brake_evidence` JSONB, `reviewed_at`, `paused_at`, `resumed_at`, `completed_at`, `cancelled_at`, times | One open plan per configuration. Reviewer differs from author. The three brake settings are all set or all empty, and within their limits. Only a plan with a brake can be paused. |
| `rollout_steps` | `rollout_plan_id`, `sequence`, `scheduled_at`, `weights` JSONB, `state`, `applied_version_id`, `applied_at`, times | Sequence unique in the plan. An applied step names its version and time. |

### Access, history and counters

| Table | Columns | Rules |
| --- | --- | --- |
| `api_keys` | `environment_id`, `name`, `public_prefix`, `secret_digest`, `scopes`, `created_by_id`, `rotated_from_id`, `expires_at`, `revoked_at`, `last_used_at`, times | Prefix unique. At least one known scope. The key itself isn't stored. |
| `audit_events` | `organization_id`, `actor_id`, `actor_type`, `action`, `resource_type`, `resource_id`, `resource_label`, `project_id`, `environment_id`, `request_id`, `reason`, `before` and `after` JSONB, `created_at` | Append-only. A person's event always names the person. |
| `outbox_events` | `event_type`, `aggregate_id`, `payload` JSONB, `dedupe_key`, `attempts`, `available_at`, `processed_at`, `last_error`, times | Dedupe key unique |
| `evaluation_buckets` | `flag_config_id`, `bucket_start`, `variant_key`, `reason`, `count`, `error_count`, `latency_sum_ms` | One row per combination and hour. Never negative, never more errors than evaluations. |
| `outcome_buckets` | `flag_config_id`, `bucket_start`, `variant_key`, `ok_count`, `error_count` | One row per variation and minute. Never negative. |
| `metric_receipts` | `environment_id`, `event_id`, `expires_at` | Id unique in the environment. Holds the ids of events and of result reports. |

The `solid_queue_*`, `solid_cache_*` and `solid_cable_*` tables belong to Rails' job, cache and live update libraries.

## Relations

```mermaid
erDiagram
  USERS ||--o{ MEMBERSHIPS : joins
  ORGANIZATIONS ||--o{ MEMBERSHIPS : has
  ORGANIZATIONS ||--o{ INVITATIONS : sends
  ORGANIZATIONS ||--o{ PROJECTS : owns
  ORGANIZATIONS ||--o{ AUDIT_EVENTS : records
  USERS |o--o{ AUDIT_EVENTS : causes
  PROJECTS ||--o{ ENVIRONMENTS : contains
  PROJECTS ||--o{ FEATURE_FLAGS : defines
  PROJECTS ||--o{ SEGMENTS : defines
  SEGMENTS ||--o{ SEGMENT_VERSIONS : versions
  FEATURE_FLAGS ||--o{ FLAG_VARIATIONS : offers
  FEATURE_FLAGS ||--o{ FLAG_CONFIGS : "is configured by"
  ENVIRONMENTS ||--o{ FLAG_CONFIGS : isolates
  ENVIRONMENTS ||--o{ API_KEYS : authenticates
  ENVIRONMENTS ||--o{ METRIC_RECEIPTS : deduplicates
  FLAG_CONFIGS ||--o{ FLAG_VERSIONS : "has history"
  FLAG_CONFIGS |o--o| FLAG_VERSIONS : "serves the current"
  FLAG_CONFIGS ||--o{ CHANGE_REQUESTS : "is changed by"
  FLAG_CONFIGS ||--o{ ROLLOUT_PLANS : "is raised by"
  ROLLOUT_PLANS ||--|{ ROLLOUT_STEPS : contains
  FLAG_VERSIONS |o--o{ ROLLOUT_STEPS : "result of"
  FLAG_CONFIGS ||--o{ EVALUATION_BUCKETS : counts
  FLAG_CONFIGS ||--o{ OUTCOME_BUCKETS : "worked or failed"

  FLAG_CONFIGS {
    bigint project_id FK
    bigint feature_flag_id FK
    bigint environment_id FK
    boolean enabled
    bigint current_version_id FK
    integer lock_version
  }
  FLAG_VERSIONS {
    bigint flag_config_id FK
    integer version_number
    jsonb snapshot
    varchar checksum
    varchar change_kind
    text reason
  }
  CHANGE_REQUESTS {
    bigint flag_config_id FK
    bigint base_version_id FK
    jsonb proposed_snapshot
    varchar proposed_checksum
    varchar kind
    bigint source_version_id FK
    varchar state
    bigint requester_id FK
    bigint reviewer_id FK
  }
  ROLLOUT_PLANS {
    bigint flag_config_id FK
    bigint expected_version_id FK
    varchar target_variation
    varchar state
    varchar brake_action
    integer brake_max_increase
    integer brake_min_outcomes
    jsonb brake_evidence
  }
  OUTCOME_BUCKETS {
    bigint flag_config_id FK
    timestamp bucket_start
    varchar variant_key
    bigint ok_count
    bigint error_count
  }
  ROLLOUT_STEPS {
    bigint rollout_plan_id FK
    integer sequence
    timestamp scheduled_at
    jsonb weights
    varchar state
  }
```

## What a snapshot holds

```json
{
  "schema": 1,
  "enabled": true,
  "value_type": "boolean",
  "variations": [{ "key": "on", "value": true }, { "key": "off", "value": false }],
  "off_variation": "off",
  "default_variation": "off",
  "default_weights": { "on": 1000, "off": 9000 },
  "salt": "32 hexadecimal characters",
  "rules": [
    {
      "id": "staff",
      "name": "Internal staff",
      "conditions": [{ "type": "segment", "segment_version_id": 1 }],
      "serve": { "variation": "on" }
    }
  ]
}
```

Weights are basis points and add up to 10,000. A snapshot has at most 20 rules and 128 KB. The checksum is SHA-256 over the JSON with sorted keys, so it survives the way PostgreSQL stores JSONB.

The validator refuses a snapshot that names an unknown variation, changes a variation's value, or pins a segment of another project. It runs inside the transaction for every write.

## Rules enforced by the database

These hold even if application code is wrong.

**Composite foreign keys**

| Constraint | Prevents |
| --- | --- |
| `flag_configs (feature_flag_id, project_id)` to `feature_flags (id, project_id)` | A configuration for another project's flag |
| `flag_configs (environment_id, project_id)` to `environments (id, project_id)` | A configuration for another project's environment |
| `flag_configs (current_version_id, id)` to `flag_versions (id, flag_config_id)` | Serving another configuration's version |
| `change_requests (base_version_id, flag_config_id)` and `(applied_version_id, flag_config_id)` | Reviewing or applying across configurations |
| `rollout_plans (expected_version_id, flag_config_id)` | A plan based on another configuration's version |

**Triggers**

| Trigger | Prevents |
| --- | --- |
| `flag_versions_append_only`, `segment_versions_append_only` | Changing or deleting history |
| `audit_events_append_only` | Changing audit events, or deleting them outside the explicit purge |
| `flag_variations_immutable` | Changing a variation's key or value |
| `change_requests_freeze_submitted` | Changing a proposal after it was submitted |

**Deletes** are restricted: a parent with history can't be deleted. Projects, flags, segments and variations are archived instead.

**Nullable columns in unique rules** are handled with partial indexes, such as one open invitation per address `WHERE accepted_at IS NULL AND revoked_at IS NULL`.

## Transactions and locking

Everything that changes what a flag serves uses this order:

1. `SELECT ... FOR UPDATE` on the configuration
2. Compare `current_version_id` with the version the person saw. A difference ends in HTTP 409.
3. Validate the new snapshot
4. Insert the version, then move the pointer
5. Mark open requests and plans for the old version as out of date
6. Insert the audit event and the outbox event
7. Commit

Change requests and rollout plans lock the configuration first and themselves second. Member changes lock the organization, so two owners can't remove each other at the same time.

The outbox is read with `FOR UPDATE SKIP LOCKED`, so several workers share it without waiting for each other.

Counters are written with one `INSERT ... ON CONFLICT DO UPDATE` per request, with rows in a fixed order to rule out deadlocks. Results of a report share a transaction with its receipt, so a report counts completely or not at all. The transaction for evaluation counts, and the one for throttling counters, sets `synchronous_commit` to `off`: the answer doesn't wait for the disk. If the database server crashes, the last moments of counting can be missing. Every other write is fully durable.

## Indexes for frequent questions

| Index | Used for |
| --- | --- |
| `audit_events (organization_id, created_at DESC, id DESC)` | Newest audit events, page by page |
| `rollout_steps (state, scheduled_at)` | Due steps |
| `outbox_events (available_at, id) WHERE processed_at IS NULL` | Undelivered events |
| `evaluation_buckets (flag_config_id, bucket_start, variant_key, reason)` | Counting and charts |
| `outcome_buckets (flag_config_id, bucket_start, variant_key)` | Counting results and comparing them |
| `api_keys (public_prefix)` | Finding a key |
| `feature_flags` GIN on `tags` | Filtering by tag |

Every foreign key has an index as well.

## Retention

| Data | Kept for | Removed by |
| --- | --- | --- |
| Evaluation counters | 90 days, adjustable from 7 to 3,650 | Daily job |
| Results per minute | 30 days | Daily job |
| Telemetry receipts | 24 hours | Daily job |
| Delivered outbox events | 14 days | Daily job |
| Versions and segment versions | Always | Nothing |
| Audit events | Always, until an owner purges them | **Settings**, for events older than the retention period (365 days unless changed) |

A purge is the only way the application deletes audit events. It needs an owner, sets a flag that lasts for one transaction, and writes an audit event about itself. Archiving or removing other things never touches the audit log.

## Differences from the plan

| Difference | Reason |
| --- | --- |
| `metric_receipts` are unique per environment instead of globally | One customer's event ids can't block another's |
| `environments.kind` next to `production` | Staging and development have different permissions |
| Reviewer columns on `rollout_plans` | A production plan is approved as a whole |
| Brake columns on `rollout_plans`, and `outcome_buckets` | Added after the plan, for the automatic brake |
| `change_requests.source_version_id` | Added after the plan, for copies between environments |
| Label, reason, project and environment on `audit_events` | Events stay readable and filterable after their subject changes |
