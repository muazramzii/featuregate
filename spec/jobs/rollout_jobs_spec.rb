require "rails_helper"

RSpec.describe RolloutScheduleJob do
  let(:workspace) { TestWorkspace.new }
  let(:config) { workspace.configure(workspace.config(workspace.flag, "staging"), enabled: true) }

  def plan!(*steps)
    inputs = steps.map { |percent, at| Releases::RolloutWorkflow::StepInput.new(basis_points: percent * 100, scheduled_at: at) }
    Releases::RolloutWorkflow.create!(config: config, membership: workspace.member("qa"), base_version_id: config.current_version_id, variation: "on", steps: inputs, reason: "QA")
  end

  it "walks a schedule to the end as time passes" do
    plan = plan!([ 10, 1.hour.from_now ], [ 50, 2.hours.from_now ], [ 100, 3.hours.from_now ])
    tick = -> { perform_enqueued_jobs(only: [ described_class, ApplyRolloutStepJob ]) { described_class.perform_later } }

    tick.call
    expect(plan.reload.rollout_steps.map(&:state).uniq).to eq([ "pending" ])
    [ [ 61, 1_000 ], [ 121, 5_000 ], [ 181, 10_000 ] ].each do |minutes, points|
      travel(minutes.minutes) { tick.call }
      expect(config.reload.snapshot["default_weights"]["on"]).to eq(points)
    end
    expect(plan.reload).to be_completed
  end

  it "ignores duplicate, unknown and cancelled steps" do
    plan = plan!([ 50, 1.hour.from_now ])
    step = plan.rollout_steps.sole
    ApplyRolloutStepJob.perform_now(0)
    Releases::RolloutWorkflow.new(plan, workspace.member("qa")).cancel!
    travel(2.hours) do
      3.times { ApplyRolloutStepJob.perform_now(step.id) }
      described_class.perform_now
      expect(ApplyRolloutStepJob).not_to have_been_enqueued
    end
    expect(config.reload.snapshot["default_weights"]).to be_nil
  end
end
