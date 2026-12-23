class CreateReleaseWorkflow < ActiveRecord::Migration[8.1]
  def change
    create_table :change_requests do |t|
      t.references :flag_config, null: false, foreign_key: { on_delete: :restrict }, index: false
      t.bigint :base_version_id, null: false
      t.jsonb :proposed_snapshot, null: false
      t.string :proposed_checksum, null: false, limit: 64
      t.string :kind, null: false, default: "change"
      t.string :state, null: false, default: "draft"
      t.references :requester, null: false, foreign_key: { to_table: :users, on_delete: :restrict }
      t.references :reviewer, foreign_key: { to_table: :users, on_delete: :restrict }
      t.text :reason, null: false
      t.text :review_note, null: false, default: ""
      t.datetime :submitted_at
      t.datetime :reviewed_at
      t.datetime :applied_at
      t.bigint :applied_version_id
      t.timestamps
    end
    add_index :change_requests, %i[state created_at]
    add_index :change_requests, %i[flag_config_id state]
    add_index :change_requests, %i[base_version_id flag_config_id]
    add_foreign_key :change_requests, :flag_versions, column: %i[base_version_id flag_config_id],
      primary_key: %i[id flag_config_id], on_delete: :restrict, name: "fk_change_requests_base_version_same_config"
    add_foreign_key :change_requests, :flag_versions, column: %i[applied_version_id flag_config_id],
      primary_key: %i[id flag_config_id], on_delete: :restrict, name: "fk_change_requests_applied_version_same_config"
    add_check_constraint :change_requests,
      "state IN ('draft', 'pending', 'approved', 'rejected', 'applied', 'cancelled', 'stale')", name: "change_requests_state_check"
    add_check_constraint :change_requests, "kind IN ('change', 'rollback')", name: "change_requests_kind_check"
    add_check_constraint :change_requests, "reviewer_id IS NULL OR reviewer_id <> requester_id",
      name: "change_requests_separation_of_duties"
    add_check_constraint :change_requests,
      "state NOT IN ('approved', 'applied', 'rejected') OR (reviewer_id IS NOT NULL AND reviewed_at IS NOT NULL)",
      name: "change_requests_reviewed_states_have_reviewer"
    add_check_constraint :change_requests, "(state = 'applied') = (applied_at IS NOT NULL AND applied_version_id IS NOT NULL)",
      name: "change_requests_applied_state_consistent"

    create_table :rollout_plans do |t|
      t.references :flag_config, null: false, foreign_key: { on_delete: :restrict }, index: false
      t.bigint :expected_version_id, null: false
      t.string :state, null: false
      t.references :created_by, null: false, foreign_key: { to_table: :users, on_delete: :restrict }
      t.references :reviewer, foreign_key: { to_table: :users, on_delete: :restrict }
      t.text :reason, null: false
      t.string :stop_reason, null: false, default: ""
      t.datetime :reviewed_at
      t.datetime :completed_at
      t.datetime :cancelled_at
      t.timestamps
    end
    add_index :rollout_plans, :flag_config_id, unique: true,
      where: "state IN ('pending_approval', 'active')", name: "index_rollout_plans_one_open_per_config"
    add_index :rollout_plans, %i[expected_version_id flag_config_id]
    add_index :rollout_plans, %i[state created_at]
    add_foreign_key :rollout_plans, :flag_versions, column: %i[expected_version_id flag_config_id],
      primary_key: %i[id flag_config_id], on_delete: :restrict, name: "fk_rollout_plans_expected_version_same_config"
    add_check_constraint :rollout_plans,
      "state IN ('pending_approval', 'active', 'completed', 'cancelled', 'rejected', 'stale')", name: "rollout_plans_state_check"
    add_check_constraint :rollout_plans, "reviewer_id IS NULL OR reviewer_id <> created_by_id",
      name: "rollout_plans_separation_of_duties"

    create_table :rollout_steps do |t|
      t.references :rollout_plan, null: false, foreign_key: { on_delete: :restrict }, index: false
      t.integer :sequence, null: false
      t.datetime :scheduled_at
      t.jsonb :weights, null: false
      t.string :state, null: false, default: "pending"
      t.references :applied_version, foreign_key: { to_table: :flag_versions, on_delete: :restrict }
      t.datetime :applied_at
      t.timestamps
    end
    add_index :rollout_steps, %i[rollout_plan_id sequence], unique: true
    add_index :rollout_steps, %i[state scheduled_at]
    add_check_constraint :rollout_steps, "sequence > 0", name: "rollout_steps_sequence_positive"
    add_check_constraint :rollout_steps, "state IN ('pending', 'applied', 'cancelled')", name: "rollout_steps_state_check"
    add_check_constraint :rollout_steps, "(state = 'applied') = (applied_version_id IS NOT NULL AND applied_at IS NOT NULL)",
      name: "rollout_steps_applied_state_consistent"
  end
end
