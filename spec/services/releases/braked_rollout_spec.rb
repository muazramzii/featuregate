require "rails_helper"

RSpec.describe "A rollout with a brake" do
  let(:workspace) { TestWorkspace.new }
  let(:config) { workspace.configure(workspace.config(workspace.flag, "production"), enabled: true, rules: [ rule("Staff", condition("staff", "equals", true), { "variation" => "on" }) ]) }

  def workflow(plan, role = nil) = Releases::RolloutWorkflow.new(plan.reload, role && workspace.member(role))

  def fail_badly(at: 2.minutes.from_now) = report(config, at: at, on: [ 60, 40 ], off: [ 990, 10 ])

  def go_well(at: 2.minutes.from_now) = report(config, at: at, on: [ 100, 0 ], off: [ 1_000, 0 ])

  def share = config.reload.snapshot["default_weights"]

  it "holds the percentage, remembers why and tells the people involved" do
    plan = rollout_with_brake(config, [ 10 ], [ 50 ])
    fail_badly
    travel(3.minutes) { expect(workflow(plan).check_brake!).to eq(:stopped) }

    expect(plan.reload).to have_attributes(state: "paused", stop_reason: "on failed in 40.0% of 100 results, off failed in 1.0% of 1,000 results")
    expect(plan.brake_reading.comparison.target).to have_attributes(ok: 60, errors: 40)
    expect(share).to eq("on" => 1_000, "off" => 9_000)
    expect(plan.rollout_steps.map(&:state)).to eq(%w[applied pending])
    expect(AuditEvent.where(action: "rollout_plan.paused").sole).to have_attributes(actor_type: "system", reason: plan.stop_reason)

    perform_enqueued_jobs { Outbox.drain }
    expect(ActionMailer::Base.deliveries.flat_map(&:to)).to match_array([ workspace.user("developer"), workspace.user("release_manager") ].map(&:email))
    expect(ActionMailer::Base.deliveries.last.body.to_s).to include("on failed in 40.0%", "/rollouts/#{plan.id}", "10% on, 90% off")
  end

  it "puts everyone back, but leaves the rules alone" do
    plan = rollout_with_brake(config, [ 10 ], [ 50 ], [ 100 ], run: 2, action: "revert")
    before = config.reload.snapshot
    fail_badly
    travel(3.minutes) { expect(workflow(plan).check_brake!).to eq(:stopped) }

    expect(plan.reload).to be_reverted
    expect(plan.rollout_steps.map(&:state)).to eq(%w[applied applied cancelled])
    expect(config.reload.current_version).to have_attributes(change_kind: "brake", author_name: "Automatic brake", version_number: 5)
    expect(config.snapshot).to eq(before.merge("default_weights" => nil, "default_variation" => "off"))
    expect(config.open_rollout_plan).to be_nil
    expect(OutboxEvent.where(event_type: "rollout_plan.stopped").count).to eq(1)
  end

  it "stops instead of taking the next step, by hand or on schedule" do
    by_hand = rollout_with_brake(config, [ 10 ], [ 50 ])
    fail_badly
    travel(3.minutes) { workflow(by_hand, "release_manager").advance!(step_id: by_hand.next_step.id) }
    expect(by_hand.reload).to be_paused
    workflow(by_hand, "release_manager").cancel!

    OutcomeBucket.delete_all
    scheduled = rollout_with_brake(config, [ 20 ], [ 50, 1.hour.from_now ])
    fail_badly
    travel(61.minutes) { expect(workflow(scheduled).run_scheduled!(step_id: scheduled.next_step.id)).to eq(:stopped) }
    expect(share).to eq("on" => 2_000, "off" => 8_000)
  end

  it "holds a scheduled step back until there are results, and keeps the gaps after it" do
    plan = rollout_with_brake(config, [ 10 ], [ 50, 1.hour.from_now ], [ 100, 3.hours.from_now ])
    second, third = plan.rollout_steps.last(2)
    due = third.scheduled_at
    travel(65.minutes) { expect(workflow(plan).run_scheduled!(step_id: second.id)).to eq(:waiting) }
    expect(plan.reload).to be_active

    go_well(at: 90.minutes.from_now)
    travel(2.hours) { expect(workflow(plan).run_scheduled!(step_id: second.id)).to eq(:applied) }
    expect(share).to eq("on" => 5_000, "off" => 5_000)
    expect(third.reload.scheduled_at).to be_within(1.second).of(due + 1.hour)
  end

  it "does not move the schedule for a step that is on time" do
    plan = rollout_with_brake(config, [ 10 ], [ 50, 1.hour.from_now ], [ 100, 3.hours.from_now ])
    due = plan.rollout_steps.last.scheduled_at
    go_well
    travel_to(plan.next_step.scheduled_at + 30.seconds) { expect(workflow(plan).run_scheduled!(step_id: plan.next_step.id)).to eq(:applied) }
    expect(plan.rollout_steps.last.reload.scheduled_at).to eq(due)
  end

  it "lets a person go on without enough results, but not the schedule" do
    plan = rollout_with_brake(config, [ 10 ], [ 50 ])
    workflow(plan, "release_manager").advance!(step_id: plan.next_step.id)
    expect(plan.reload).to be_completed
  end

  it "continues when someone with the right to it gives a reason, and forgets the old results" do
    plan = rollout_with_brake(config, [ 10 ], [ 50 ])
    fail_badly
    travel 3.minutes
    workflow(plan).check_brake!
    expect { workflow(plan, "release_manager").advance!(step_id: plan.next_step.id) }.to raise_error(DomainError::InvalidState)
    expect { workflow(plan, "release_manager").resume!(reason: " ") }.to raise_error(DomainError::Invalid)
    expect { workflow(plan, "developer").resume!(reason: "Fixed") }.to raise_error(Pundit::NotAuthorizedError)

    workflow(plan, "release_manager").resume!(reason: "The address service is back")
    expect(plan.reload).to have_attributes(state: "active", stop_reason: "", brake_evidence: {})
    expect(AuditEvent.where(action: "rollout_plan.resumed").sole.reason).to eq("The address service is back")
    travel(2.minutes) { expect(workflow(plan).check_brake!).to eq(:waiting) }
    expect { workflow(plan, "release_manager").resume!(reason: "Again") }.to raise_error(DomainError::InvalidState)
  end

  it "still obeys the kill switch, a cancellation and an edit while it is stopped" do
    paused = lambda do |percent|
      OutcomeBucket.delete_all
      workspace.configure(config, enabled: true) unless config.reload.enabled?
      rollout_with_brake(config, [ percent ], [ 50 ]).tap do |plan|
        fail_badly
        travel(3.minutes) { workflow(plan).check_brake! }
        expect(plan.reload).to be_paused
      end
    end
    killed = paused.call(10)
    Flags::KillSwitch.call(config: config, membership: workspace.member("release_manager"), reason: "Errors")
    expect(killed.reload).to be_cancelled
    cancelled = paused.call(20)
    workflow(cancelled, "release_manager").cancel!
    expect(cancelled.reload).to be_cancelled
    outdated = paused.call(30)
    workspace.configure(config, default_variation: "on", default_weights: nil)
    expect(outdated.reload).to be_stale
  end

  it "leaves plans alone that have no brake, have not started or are over" do
    plain = rollout_with_brake(config, [ 10 ], [ 50 ])
    plain.update!(brake_action: nil, brake_max_increase: nil, brake_min_outcomes: nil)
    fail_badly
    travel 3.minutes
    expect(workflow(plain).check_brake!).to eq(:skipped)
    expect(RolloutPlan.watched).to be_empty
    workflow(plain, "release_manager").advance!(step_id: plain.next_step.id)
    expect(share).to eq("on" => 5_000, "off" => 5_000)

    waiting = rollout_with_brake(config, [ 60 ], [ 70 ], run: 0)
    expect(workflow(waiting).check_brake!).to eq(:skipped)
    expect(RolloutPlan.watched).to be_empty
    workflow(waiting, "release_manager").cancel!
    expect(workflow(waiting).check_brake!).to eq(:skipped)
  end

  it "puts back the weights of an earlier rollout, not always a single variation" do
    first = rollout_with_brake(config, [ 20 ])
    expect(first).to be_completed
    second = rollout_with_brake(config, [ 50 ], [ 100 ], action: "revert")
    fail_badly
    travel(3.minutes) { workflow(second).check_brake! }
    expect(share).to eq("on" => 2_000, "off" => 8_000)
  end

  it "refuses settings outside the limits" do
    expect { rollout_with_brake(config, [ 10 ], run: 0, min_outcomes: 5) }.to raise_error(DomainError::Invalid, /between 20 and 100,000/)
    expect(RolloutPlan.count).to eq(0)
  end

  it "writes to nobody who has left, and to nobody at all once someone has decided" do
    plan = rollout_with_brake(config, [ 10 ], [ 50 ])
    fail_badly
    travel(3.minutes) { workflow(plan).check_brake! }
    workspace.member("developer").destroy!
    perform_enqueued_jobs { Outbox.drain }
    expect(ActionMailer::Base.deliveries.flat_map(&:to)).to eq([ workspace.user("release_manager").email ])

    ActionMailer::Base.deliveries.clear
    event = OutboxEvent.find_by!(event_type: "rollout_plan.stopped")
    workflow(plan, "release_manager").cancel!
    perform_enqueued_jobs { Outbox::Handlers.call(event) }
    expect(ActionMailer::Base.deliveries).to be_empty
  end
end
