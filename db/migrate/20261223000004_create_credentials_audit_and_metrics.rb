class CreateCredentialsAuditAndMetrics < ActiveRecord::Migration[8.1]
  def change
    create_table :api_keys do |t|
      t.references :environment, null: false, foreign_key: { on_delete: :restrict }
      t.references :created_by, foreign_key: { to_table: :users, on_delete: :restrict }
      t.references :rotated_from, foreign_key: { to_table: :api_keys, on_delete: :nullify }
      t.string :name, null: false, limit: 120
      t.string :public_prefix, null: false, limit: 16
      t.string :secret_digest, null: false, limit: 64
      t.string :scopes, array: true, null: false, default: []
      t.datetime :expires_at
      t.datetime :revoked_at
      t.datetime :last_used_at
      t.timestamps
    end
    add_index :api_keys, :public_prefix, unique: true
    add_check_constraint :api_keys, "scopes <@ ARRAY['evaluate', 'events']::varchar[] AND cardinality(scopes) > 0",
      name: "api_keys_scopes_check"

    create_table :audit_events do |t|
      t.references :organization, null: false, foreign_key: { on_delete: :restrict }, index: false
      t.references :actor, foreign_key: { to_table: :users, on_delete: :restrict }
      t.string :actor_type, null: false, default: "user"
      t.string :action, null: false, limit: 80
      t.string :resource_type, null: false, limit: 80
      t.bigint :resource_id
      t.string :resource_label, null: false, default: "", limit: 255
      t.bigint :project_id
      t.bigint :environment_id
      t.string :request_id, limit: 64
      t.text :reason, null: false, default: ""
      t.jsonb :before, null: false, default: {}
      t.jsonb :after, null: false, default: {}
      t.datetime :created_at, null: false
    end
    add_index :audit_events, %i[organization_id created_at id], order: { created_at: :desc, id: :desc },
      name: "index_audit_events_on_organization_and_time"
    add_index :audit_events, %i[organization_id action]
    add_index :audit_events, %i[resource_type resource_id]
    add_check_constraint :audit_events, "actor_type IN ('user', 'system')", name: "audit_events_actor_type_check"
    add_check_constraint :audit_events, "actor_type <> 'user' OR actor_id IS NOT NULL", name: "audit_events_user_has_actor"

    create_table :outbox_events do |t|
      t.string :event_type, null: false, limit: 80
      t.bigint :aggregate_id, null: false
      t.jsonb :payload, null: false, default: {}
      t.string :dedupe_key, null: false, limit: 160
      t.integer :attempts, null: false, default: 0
      t.datetime :available_at, null: false, default: -> { "CURRENT_TIMESTAMP" }
      t.datetime :processed_at
      t.text :last_error
      t.timestamps
    end
    add_index :outbox_events, :dedupe_key, unique: true
    add_index :outbox_events, %i[available_at id], where: "processed_at IS NULL", name: "index_outbox_events_unprocessed"
    add_index :outbox_events, %i[event_type aggregate_id]

    create_table :evaluation_buckets do |t|
      t.references :flag_config, null: false, foreign_key: { on_delete: :restrict }, index: false
      t.datetime :bucket_start, null: false
      # Empty string means "caller fallback": NULL would defeat the unique index.
      t.string :variant_key, null: false, default: "", limit: 64
      t.string :reason, null: false, limit: 32
      t.bigint :count, null: false, default: 0
      t.bigint :error_count, null: false, default: 0
      t.decimal :latency_sum_ms, null: false, default: 0, precision: 18, scale: 3
    end
    add_index :evaluation_buckets, %i[flag_config_id bucket_start variant_key reason], unique: true,
      name: "index_evaluation_buckets_unique_counter"
    add_index :evaluation_buckets, :bucket_start
    add_check_constraint :evaluation_buckets, "count >= 0 AND error_count >= 0 AND error_count <= count AND latency_sum_ms >= 0",
      name: "evaluation_buckets_non_negative"

    create_table :metric_receipts do |t|
      t.references :environment, null: false, foreign_key: { on_delete: :restrict }, index: false
      t.string :event_id, null: false, limit: 64
      t.datetime :expires_at, null: false
    end
    # Scoped to the environment so one tenant cannot claim another tenant's event ids.
    add_index :metric_receipts, %i[environment_id event_id], unique: true
    add_index :metric_receipts, :expires_at
  end
end
