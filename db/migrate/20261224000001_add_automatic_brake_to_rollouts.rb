class AddAutomaticBrakeToRollouts < ActiveRecord::Migration[8.1]
  STATES = %w[pending_approval active completed cancelled rejected stale].freeze
  OPEN_STATES = %w[pending_approval active].freeze

  def up
    add_column :rollout_plans, :target_variation, :string, limit: 64
    execute BACKFILL_TARGET
    change_column_null :rollout_plans, :target_variation, false

    change_table :rollout_plans, bulk: true do |t|
      # All three are empty for a plan without a brake.
      t.string :brake_action
      t.integer :brake_max_increase
      t.integer :brake_min_outcomes
      t.jsonb :brake_evidence, null: false, default: {}
      t.datetime :paused_at
      t.datetime :resumed_at
    end
    add_check_constraint :rollout_plans, "num_nulls(brake_action, brake_max_increase, brake_min_outcomes) IN (0, 3)", name: "rollout_plans_brake_complete"
    add_check_constraint :rollout_plans,
      "brake_action IN ('hold', 'revert') AND brake_max_increase BETWEEN 1 AND 5000 AND brake_min_outcomes BETWEEN 20 AND 100000", name: "rollout_plans_brake_limits"
    add_check_constraint :rollout_plans, "state <> 'paused' OR (paused_at IS NOT NULL AND brake_action IS NOT NULL)", name: "rollout_plans_paused_by_brake"
    replace_states(STATES + %w[paused reverted], OPEN_STATES + %w[paused])

    create_table :outcome_buckets do |t|
      t.references :flag_config, null: false, foreign_key: { on_delete: :restrict }, index: false
      t.datetime :bucket_start, null: false
      t.string :variant_key, null: false, limit: 64
      t.bigint :ok_count, null: false, default: 0
      t.bigint :error_count, null: false, default: 0
    end
    add_index :outcome_buckets, %i[flag_config_id bucket_start variant_key], unique: true, name: "index_outcome_buckets_unique_counter"
    add_index :outcome_buckets, :bucket_start
    add_check_constraint :outcome_buckets, "ok_count >= 0 AND error_count >= 0", name: "outcome_buckets_non_negative"
  end

  def down
    drop_table :outcome_buckets
    execute "UPDATE rollout_plans SET state = 'cancelled', cancelled_at = COALESCE(cancelled_at, now()) WHERE state IN ('paused', 'reverted')"
    remove_check_constraint :rollout_plans, name: "rollout_plans_paused_by_brake"
    replace_states(STATES, OPEN_STATES)
    remove_columns :rollout_plans, :target_variation, :brake_action, :brake_max_increase, :brake_min_outcomes, :brake_evidence, :paused_at, :resumed_at
  end

  private

  def replace_states(states, open_states)
    remove_check_constraint :rollout_plans, name: "rollout_plans_state_check"
    add_check_constraint :rollout_plans, "state IN (#{quoted(states)})", name: "rollout_plans_state_check"
    remove_index :rollout_plans, name: "index_rollout_plans_one_open_per_config"
    add_index :rollout_plans, :flag_config_id, unique: true, where: "state IN (#{quoted(open_states)})", name: "index_rollout_plans_one_open_per_config"
  end

  def quoted(values) = values.map { |value| connection.quote(value) }.join(", ")

  # The share that grows from the first step to the last belongs to the target.
  # A plan with one step has no such trend, so there it is the variation that is
  # not the default.
  BACKFILL_TARGET = <<~SQL.freeze
    UPDATE rollout_plans plan
    SET target_variation = COALESCE(
      (SELECT final.key FROM jsonb_each_text(ends.last_weights) final JOIN jsonb_each_text(ends.first_weights) initial USING (key)
        WHERE final.value::integer > initial.value::integer LIMIT 1),
      (SELECT key FROM jsonb_object_keys(ends.first_weights) key WHERE key <> version.snapshot ->> 'default_variation' LIMIT 1))
    FROM flag_versions version, (
      SELECT rollout_plan_id, (array_agg(weights ORDER BY sequence))[1] AS first_weights, (array_agg(weights ORDER BY sequence DESC))[1] AS last_weights
      FROM rollout_steps GROUP BY rollout_plan_id
    ) ends
    WHERE version.id = plan.expected_version_id AND ends.rollout_plan_id = plan.id
  SQL
end
