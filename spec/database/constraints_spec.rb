require "rails_helper"

# These go around the models on purpose: they check what PostgreSQL itself
# refuses, which is what still holds if application code has a bug.
RSpec.describe "Database constraints" do
  let!(:workspace) { TestWorkspace.new }
  let!(:flag) { workspace.flag }
  let!(:config) { workspace.config(flag, "production") }

  def sql(statement, *binds) = ActiveRecord::Base.connection.execute(ActiveRecord::Base.sanitize_sql([ statement, *binds ]))

  def refused(error = ActiveRecord::StatementInvalid, message = nil)
    expect { ActiveRecord::Base.transaction(requires_new: true) { yield } }.to raise_error(error, message)
  end

  it "keeps a config's flag and environment in one project" do
    other = TestWorkspace.new
    foreign = other.environment("staging")
    refused(ActiveRecord::InvalidForeignKey, /environment_same_project/) do
      sql("INSERT INTO flag_configs (project_id, feature_flag_id, environment_id, created_at, updated_at) VALUES (?, ?, ?, now(), now())", workspace.project.id, flag.id, foreign.id)
    end
    refused(ActiveRecord::InvalidForeignKey, /flag_same_project/) do
      sql("INSERT INTO flag_configs (project_id, feature_flag_id, environment_id, created_at, updated_at) VALUES (?, ?, ?, now(), now())", other.project.id, flag.id, foreign.id)
    end
  end

  it "keeps versions attached to their own config" do
    foreign = workspace.config(flag, "staging").current_version_id
    refused(ActiveRecord::InvalidForeignKey, /current_version_is_own/) { sql("UPDATE flag_configs SET current_version_id = ? WHERE id = ?", foreign, config.id) }
    refused(ActiveRecord::InvalidForeignKey, /base_version_same_config/) do
      sql("INSERT INTO change_requests (flag_config_id, base_version_id, proposed_snapshot, proposed_checksum, requester_id, reason, created_at, updated_at) VALUES (?, ?, '{}', 'x', ?, 'r', now(), now())", config.id, foreign, workspace.user("owner").id)
    end
  end

  it "makes history append-only" do
    workspace.segment
    { "flag_versions" => "reason", "segment_versions" => "version_number", "audit_events" => "reason" }.each do |table, column|
      value = column == "reason" ? "'x'" : "99"
      refused(ActiveRecord::StatementInvalid, /append-only/) { sql("UPDATE #{table} SET #{column} = #{value}") }
      refused(ActiveRecord::StatementInvalid, /append-only/) { sql("DELETE FROM #{table}") }
    end
    expect { config.current_version.update!(reason: "x") }.to raise_error(ActiveRecord::ReadOnlyRecord)
  end

  it "freezes variation keys and values but not names" do
    refused(ActiveRecord::StatementInvalid, /immutable/) { sql("UPDATE flag_variations SET value = 'null'") }
    refused(ActiveRecord::StatementInvalid, /immutable/) { sql("UPDATE flag_variations SET key = 'x'") }
    expect { sql("UPDATE flag_variations SET name = 'Renamed' WHERE feature_flag_id = ?", flag.id) }.not_to raise_error
  end

  it "freezes a submitted proposal and separates requester from reviewer" do
    request = Releases::ChangeRequestWorkflow.propose!(config: config, membership: workspace.member("developer"), base_version_id: config.current_version_id, reason: "x") { |s| s.merge("enabled" => true) }
    refused(ActiveRecord::StatementInvalid, /cannot be edited/) { sql("UPDATE change_requests SET proposed_snapshot = '{}' WHERE id = ?", request.id) }
    refused(ActiveRecord::StatementInvalid, /cannot be edited/) { sql("UPDATE change_requests SET kind = 'copy', source_version_id = base_version_id WHERE id = ?", request.id) }
    refused(ActiveRecord::CheckViolation, /separation_of_duties/) { sql("UPDATE change_requests SET reviewer_id = requester_id WHERE id = ?", request.id) }
    refused(ActiveRecord::CheckViolation, /reviewed_states/) { sql("UPDATE change_requests SET state = 'approved' WHERE id = ?", request.id) }
    refused(ActiveRecord::CheckViolation, /applied_state/) { sql("UPDATE change_requests SET state = 'applied', reviewer_id = ?, reviewed_at = now() WHERE id = ?", workspace.user("owner").id, request.id) }
  end

  it "enforces uniqueness without nullable gaps" do
    refused(ActiveRecord::RecordNotUnique) { sql("INSERT INTO memberships (organization_id, user_id, role, created_at, updated_at) VALUES (?, ?, 'viewer', now(), now())", workspace.organization.id, workspace.user("owner").id) }
    create(:user, email: "case@example.test")
    refused(ActiveRecord::RecordNotUnique) { sql("INSERT INTO users (name, email, encrypted_password, created_at, updated_at) VALUES ('x', 'CASE@example.test', 'x', now(), now())") }
    bucket = "INSERT INTO evaluation_buckets (flag_config_id, bucket_start, variant_key, reason, count) VALUES (?, '2026-01-01', '', 'ERROR', 1)"
    sql(bucket, config.id)
    refused(ActiveRecord::RecordNotUnique) { sql(bucket, config.id) }
    refused(ActiveRecord::NotNullViolation) { sql("INSERT INTO evaluation_buckets (flag_config_id, bucket_start, variant_key, reason, count) VALUES (?, '2026-01-01', NULL, 'ERROR', 1)", config.id) }
  end

  it "limits enumerated and numeric columns" do
    api_key = workspace.api_key.first
    qa = workspace.member("qa")
    refused(ActiveRecord::CheckViolation) { sql("UPDATE memberships SET role = 'root' WHERE id = ?", qa.id) }
    refused(ActiveRecord::CheckViolation) { sql("UPDATE environments SET production = false WHERE id = ?", workspace.environment("production").id) }
    refused(ActiveRecord::CheckViolation) { sql("UPDATE api_keys SET scopes = '{admin}' WHERE id = ?", api_key.id) }
    refused(ActiveRecord::CheckViolation) { sql("UPDATE feature_flags SET lifecycle = 'archived' WHERE id = ?", flag.id) }
  end

  it "does not delete a parent out from under its history" do
    # PostgreSQL 18 has an error code of its own for ON DELETE RESTRICT.
    still_used = /referenced from table/
    refused(ActiveRecord::StatementInvalid, still_used) { sql("DELETE FROM feature_flags WHERE id = ?", flag.id) }
    refused(ActiveRecord::StatementInvalid, still_used) { sql("DELETE FROM organizations WHERE id = ?", workspace.organization.id) }
  end

  it "accepts a brake only when it is complete and within its limits" do
    workspace.configure(config, enabled: true)
    plan = rollout_with_brake(config, [ 10 ], [ 50 ], run: 0)
    refused(ActiveRecord::CheckViolation, /brake_complete/) { sql("UPDATE rollout_plans SET brake_action = NULL") }
    refused(ActiveRecord::CheckViolation, /brake_limits/) { sql("UPDATE rollout_plans SET brake_action = 'explode'") }
    refused(ActiveRecord::CheckViolation, /brake_limits/) { sql("UPDATE rollout_plans SET brake_max_increase = 0") }
    refused(ActiveRecord::CheckViolation, /brake_limits/) { sql("UPDATE rollout_plans SET brake_min_outcomes = 19") }
    refused(ActiveRecord::CheckViolation, /paused_by_brake/) { sql("UPDATE rollout_plans SET state = 'paused'") }
    refused(ActiveRecord::NotNullViolation) { sql("UPDATE rollout_plans SET target_variation = NULL") }

    sql("UPDATE rollout_plans SET state = 'paused', paused_at = now()")
    refused(ActiveRecord::RecordNotUnique, /one_open_per_config/) do
      sql("INSERT INTO rollout_plans (flag_config_id, expected_version_id, created_by_id, state, reason, target_variation, created_at, updated_at) VALUES (?, ?, ?, 'active', 'r', 'on', now(), now())",
        config.id, plan.expected_version_id, workspace.user("owner").id)
    end
  end

  it "keeps one counter per variation and minute, and never a negative one" do
    insert = "INSERT INTO outcome_buckets (flag_config_id, bucket_start, variant_key, ok_count, error_count) VALUES (?, '2026-01-01', 'on', ?, 0)"
    sql(insert, config.id, 1)
    refused(ActiveRecord::RecordNotUnique) { sql(insert, config.id, 1) }
    refused(ActiveRecord::CheckViolation, /non_negative/) { sql("UPDATE outcome_buckets SET error_count = -1") }
  end
end
