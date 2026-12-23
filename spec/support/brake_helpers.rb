# Rollouts with a brake, and the results an app would report for them.
module BrakeHelpers
  def brake(action: "hold", max_increase: 200, min_outcomes: 100)
    Releases::Brake::Settings.new(action: action, max_increase: max_increase, min_outcomes: min_outcomes)
  end

  # steps are [percent, time]. The first `run` of them have already been applied.
  def rollout_with_brake(config, *steps, run: 1, **settings)
    inputs = steps.map { |percent, time| Releases::RolloutWorkflow::StepInput.new(basis_points: percent * 100, scheduled_at: time) }
    plan = Releases::RolloutWorkflow.create!(config: config, membership: workspace.member("developer"), base_version_id: config.reload.current_version_id, variation: "on", steps: inputs,
      reason: "Gradual", brake: brake(**settings))
    manager = workspace.member("release_manager")
    Releases::RolloutWorkflow.new(plan, manager).approve! if config.production?
    run.times { Releases::RolloutWorkflow.new(plan, workspace.member("owner")).advance!(step_id: plan.reload.next_step.id) }
    plan.reload
  end

  # report(config, on: [ 90, 10 ], off: [ 990, 10 ]) is 90 that worked and 10 that failed for "on".
  def report(config, at: Time.current, **results)
    OutcomeBucket.increment!(results.map { |variation, (ok, errors)| { flag_config_id: config.id, bucket_start: at.utc.beginning_of_minute, variant_key: variation.to_s, ok_count: ok, error_count: errors } })
  end
end

RSpec.configure { |config| config.include BrakeHelpers }
