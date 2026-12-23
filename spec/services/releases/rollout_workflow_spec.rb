require "rails_helper"

RSpec.describe Releases::RolloutWorkflow do
  let(:workspace) { TestWorkspace.new }
  let(:flag) { workspace.flag }
  let(:config) { workspace.configure(workspace.config(flag, "production"), enabled: true) }

  def step(percent, at = nil) = described_class::StepInput.new(basis_points: percent * 100, scheduled_at: at)

  def plan!(steps, by: "developer", variation: "on")
    described_class.create!(config: config, membership: workspace.member(by), base_version_id: config.current_version_id, variation: variation, steps: steps, reason: "Gradual")
  end

  def approved(steps) = plan!(steps).tap { |plan| described_class.new(plan, workspace.member("release_manager")).approve! }

  def run(step, now: Time.current) = described_class.new(step.rollout_plan.reload).run_scheduled!(step_id: step.id, now: now)

  it "waits for a second person in production and starts at once elsewhere" do
    plan = plan!([ step(50) ], by: "release_manager")
    expect(plan).to be_pending_approval
    expect { described_class.new(plan, workspace.member("release_manager")).approve! }.to raise_error(Pundit::NotAuthorizedError)
    expect { described_class.new(plan, workspace.member("release_manager")).advance!(step_id: plan.next_step.id) }.to raise_error(DomainError::InvalidState)

    staging = workspace.configure(workspace.config(flag, "staging"), enabled: true)
    direct = described_class.create!(config: staging, membership: workspace.member("qa"), base_version_id: staging.current_version_id, variation: "on", steps: [ step(50) ], reason: "QA")
    expect(direct).to be_active
  end

  it "advances by hand through every step and then completes" do
    plan = approved([ step(10), step(100) ])
    workflow = described_class.new(plan, workspace.member("release_manager"))
    first, second = plan.rollout_steps.to_a

    workflow.advance!(step_id: first.id)
    expect(config.reload.snapshot["default_weights"]).to eq("on" => 1_000, "off" => 9_000)
    expect { workflow.advance!(step_id: first.id) }.to raise_error(DomainError::StaleVersion)

    workflow.advance!(step_id: second.id)
    expect(plan.reload).to have_attributes(state: "completed", expected_version_id: config.reload.current_version_id)
    expect(config.current_version).to have_attributes(change_kind: "rollout_step", version_number: 4)
  end

  it "runs a due step once however many times the job is delivered" do
    plan = approved([ step(50, 1.hour.from_now), step(100, 2.hours.from_now) ])
    first, second = plan.rollout_steps.to_a

    expect(run(first)).to eq(:skipped)
    expect(run(second, now: 3.hours.from_now)).to eq(:skipped)
    expect(run(first, now: 61.minutes.from_now)).to eq(:applied)
    expect(run(first, now: 61.minutes.from_now)).to eq(:skipped)
    expect(config.flag_versions.where(change_kind: "rollout_step").count).to eq(1)
    expect(AuditEvent.where(action: "flag_config.rollout_step").sole).to have_attributes(actor_type: "system", actor_id: nil)
  end

  it "only lists the first pending step as due" do
    plan = approved([ step(10), step(50, 1.hour.from_now), step(100, 2.hours.from_now) ])
    travel 3.hours do
      expect(RolloutStep.due).to be_empty
      described_class.new(plan, workspace.member("owner")).advance!(step_id: plan.next_step.id)
      expect(RolloutStep.due.sole.sequence).to eq(2)
    end
  end

  it "stops when someone changes the flag outside the plan" do
    plan = approved([ step(50, 1.hour.from_now) ])
    workspace.configure(config, default_variation: "on")
    expect(plan.reload).to have_attributes(state: "stale")
    expect(plan.rollout_steps.sole).to be_cancelled
    expect(run(plan.rollout_steps.sole, now: 2.hours.from_now)).to eq(:skipped)
  end

  it "is cancelled by the kill switch and by hand" do
    plan = approved([ step(50, 1.hour.from_now) ])
    Flags::KillSwitch.call(config: config, membership: workspace.member("release_manager"), reason: "Errors")
    expect(plan.reload).to have_attributes(state: "cancelled")
    expect(config.reload).not_to be_enabled

    workspace.configure(config, enabled: true)
    other = plan!([ step(20) ])
    described_class.new(other, workspace.member("developer")).cancel!
    expect(other.reload).to be_cancelled
  end

  it "explains invalid plans" do
    attempt = ->(steps, variation: "on") { plan!(steps, variation: variation) && nil rescue $!.message }
    expect(attempt.call([])).to match(/between 1 and 10/)
    expect(attempt.call([ step(50), step(20) ])).to match(/larger than/)
    expect(attempt.call([ described_class::StepInput.new(basis_points: nil, scheduled_at: nil) ])).to match(/percentage above 0/)
    expect(attempt.call([ step(10, 2.hours.from_now), step(20, 1.hour.from_now) ])).to match(/in order/)
    expect(attempt.call([ step(10, 1.hour.ago) ])).to match(/in the future/)
    expect(attempt.call([ step(10) ], variation: "gone")).to match(/existing variation/)

    plan!([ step(10) ])
    expect(attempt.call([ step(10) ])).to match(/open rollout plan/)
  end

  it "refuses a first step that changes nothing, which could never run" do
    plan = approved([ step(10), step(50) ])
    manager = workspace.member("release_manager")
    described_class.new(plan, manager).advance!(step_id: plan.next_step.id)
    described_class.new(plan, manager).cancel!
    config.reload
    expect { plan!([ step(10), step(50) ]) }.to raise_error(DomainError::Invalid, /serves already/)
    expect(plan!([ step(20), step(50) ])).to be_pending_approval
  end

  it "needs the flag to be on" do
    off = workspace.config(workspace.flag(key: "off-flag"), "production")
    expect {
      described_class.create!(config: off, membership: workspace.member("developer"), base_version_id: off.current_version_id, variation: "on", steps: [ step(10) ], reason: "x")
    }.to raise_error(DomainError::Invalid, /Turn the flag on/)
  end
end
