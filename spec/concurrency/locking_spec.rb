require "rails_helper"

RSpec.describe "Concurrent writes", :concurrent do
  self.use_transactional_tests = false

  let!(:workspace) { TestWorkspace.new }
  let!(:flag) { workspace.flag }

  def fresh(record) = record.class.find(record.id)

  it "lets exactly one of several edits to the same version win" do
    config = workspace.config(flag, "staging")
    base = config.current_version_id
    owner = workspace.user("owner")
    results = race((1..6).to_a) do |n|
      Flags::ConfigWriter.new(fresh(config)).commit(expected_version_id: base, kind: "edit", actor: owner, reason: "Edit #{n}") { |snapshot| snapshot.merge("enabled" => true) }
    end
    expect(results.grep(FlagVersion).size).to eq(1)
    expect(results.grep(DomainError::StaleVersion).size).to eq(5)
    expect(config.reload.flag_versions.count).to eq(2)
  end

  it "applies an approved request once when two people press Apply together" do
    config = workspace.config(flag, "production")
    request = Releases::ChangeRequestWorkflow.propose!(config: config, membership: workspace.member("developer"), base_version_id: config.current_version_id, reason: "x") { |s| s.merge("enabled" => true) }
    Releases::ChangeRequestWorkflow.new(request, workspace.member("owner")).approve!
    results = race([ workspace.member("owner"), workspace.member("release_manager") ]) { |member| Releases::ChangeRequestWorkflow.new(fresh(request), member).apply! }
    expect(results.grep(ChangeRequest).size).to eq(1)
    expect(results.grep(DomainError::InvalidState).size).to eq(1)
    expect(config.reload.current_version.version_number).to eq(2)
  end

  it "runs a rollout step once when its job is delivered to several workers" do
    config = workspace.configure(workspace.config(flag, "staging"), enabled: true)
    plan = Releases::RolloutWorkflow.create!(config: config, membership: workspace.member("qa"), base_version_id: config.current_version_id, variation: "on", reason: "x",
      steps: [ Releases::RolloutWorkflow::StepInput.new(basis_points: 5_000, scheduled_at: 1.hour.from_now) ])
    step = plan.rollout_steps.sole
    results = race((1..5).to_a) { Releases::RolloutWorkflow.new(fresh(plan)).run_scheduled!(step_id: step.id, now: 2.hours.from_now) }
    expect(results.tally).to eq(applied: 1, skipped: 4)
  end

  it "stops a rollout once when its check runs on several workers" do
    config = workspace.configure(workspace.config(flag, "production"), enabled: true)
    plan = rollout_with_brake(config, [ 10 ], [ 50 ], action: "revert")
    report(config, at: 2.minutes.from_now, on: [ 60, 40 ], off: [ 990, 10 ])
    results = race((1..5).to_a) { Releases::RolloutWorkflow.new(fresh(plan)).check_brake!(now: 3.minutes.from_now) }
    expect(results.tally).to eq(stopped: 1, skipped: 4)
    expect(config.flag_versions.where(change_kind: "brake").count).to eq(1)
    expect(OutboxEvent.where(event_type: "rollout_plan.stopped").count).to eq(1)
  end

  it "never takes a step after the brake has stopped a rollout, whoever comes first" do
    config = workspace.configure(workspace.config(flag, "production"), enabled: true)
    plan = rollout_with_brake(config, [ 10 ], [ 50, 1.minute.from_now ])
    report(config, at: 2.minutes.from_now, on: [ 60, 40 ], off: [ 990, 10 ])
    step = plan.next_step
    results = race(%i[check step]) do |action|
      workflow = Releases::RolloutWorkflow.new(fresh(plan))
      action == :check ? workflow.check_brake!(now: 3.minutes.from_now) : workflow.run_scheduled!(step_id: step.id, now: 3.minutes.from_now)
    end
    expect(results.tally).to eq(stopped: 1, skipped: 1)
    expect(config.reload.snapshot["default_weights"]).to eq("on" => 1_000, "off" => 9_000)
  end

  it "counts a report once when it arrives several times at the same moment" do
    environment = workspace.environment("production")
    entries = %w[on off].map { |key| { "flag_key" => flag.key, "variation_key" => key, "ok" => 5, "errors" => 1 } }
    results = race((1..5).to_a) { |n| Analytics::Outcomes.new(environment).ingest(report_id: "report-0001", entries: n.even? ? entries : entries.reverse) }
    expect(results.map(&:duplicate).tally).to eq(false => 1, true => 4)
    expect(OutcomeBucket.group(:variant_key).sum(:ok_count)).to eq("on" => 5, "off" => 5)
  end

  it "leaves the flag off when a kill switch races with a rollout step" do
    config = workspace.configure(workspace.config(flag, "production"), enabled: true)
    plan = Releases::RolloutWorkflow.create!(config: config, membership: workspace.member("developer"), base_version_id: config.current_version_id, variation: "on", reason: "x",
      steps: [ 1_000, 5_000 ].map { |points| Releases::RolloutWorkflow::StepInput.new(basis_points: points, scheduled_at: nil) })
    manager = workspace.member("release_manager")
    Releases::RolloutWorkflow.new(plan, manager).approve!
    step = plan.reload.next_step
    results = race(%i[kill advance]) do |action|
      if action == :kill
        Flags::KillSwitch.call(config: fresh(config), membership: manager, reason: "Errors")
      else
        Releases::RolloutWorkflow.new(fresh(plan), manager).advance!(step_id: step.id)
      end
    end
    expect(results.first).to be_a(FlagVersion)
    expect(config.reload).not_to be_enabled
    expect(plan.reload).to be_cancelled
  end

  it "keeps one owner when two owners demote each other" do
    first = workspace.member("owner")
    second = workspace.organization.memberships.create!(user: create(:user), role: "owner")
    results = race([ [ first, second ], [ second, first ] ]) { |actor, target| Workspaces::Members.new(fresh(actor)).change_role!(fresh(target), "viewer") }
    expect(results.count { |result| result.is_a?(StandardError) }).to eq(1)
    expect(workspace.organization.memberships.owners.count).to eq(1)
  end

  it "accepts an invitation once" do
    _, token = Workspaces::Members.new(workspace.member("owner")).invite!(email: "one@example.test", role: "qa")
    user = create(:user, email: "one@example.test")
    results = race([ 1, 2, 3 ]) { Workspaces::Members.accept!(token: token, user: user) }
    expect(results.grep(Membership).size).to eq(1)
    expect(results.grep(DomainError::InvalidState).size).to eq(2)
  end

  it "loses no counts and does not deadlock under parallel metric writes" do
    config_ids = [ flag, workspace.flag(key: "second") ].map { |item| workspace.config(item, "production").id }
    race((1..6).to_a) do |n|
      ids = n.even? ? config_ids : config_ids.reverse
      25.times { EvaluationBucket.increment!(ids.map { |id| { flag_config_id: id, bucket_start: Time.utc(2026, 1, 1), variant_key: "on", reason: "DEFAULT", count: 1, error_count: 0, latency_sum_ms: 1 } }) }
      :done
    end
    expect(EvaluationBucket.order(:flag_config_id).pluck(:count)).to eq([ 150, 150 ])
  end

  it "delivers each outbox event to one worker" do
    config = workspace.config(flag, "staging")
    4.times { |n| workspace.configure(config, enabled: n.even?) }
    calls = Queue.new
    allow(Outbox::Handlers).to receive(:call) { |event| calls << event.id }
    delivered = race([ 1, 2, 3 ]) { Outbox.drain }
    expect(delivered.sum).to eq(4)
    expect(Array.new(calls.size) { calls.pop }.tally.values).to all(eq(1))
  end
end
