require "rails_helper"

RSpec.describe "Release workflows over HTTP" do
  let(:workspace) { TestWorkspace.new }
  let(:flag) { workspace.flag }
  let(:config) { workspace.config(flag, :production) }
  let(:base) { environment_path_for(workspace, :production) }
  let(:flag_url) { "#{base}/flags/#{flag.key}" }

  def as(role) = sign_in(workspace.user(role))

  def targeting(**overrides)
    { enabled: "true", off_variation: "off", default_variation: "off", default_mode: "rollout", default_weights: { on: "12.5", off: "87.5" } }.merge(overrides)
  end

  def propose(role: :developer, **overrides)
    as role
    patch "#{flag_url}/targeting", params: { base_version_id: config.reload.current_version_id, reason: "Try it", targeting: targeting, **overrides }
    ChangeRequest.order(:id).last
  end

  it "needs a second person between a production change and production" do
    request = propose
    expect(response).to redirect_to("#{base}/changes/#{request.id}")
    expect(config.reload.current_version.version_number).to eq(1)

    post "#{base}/changes/#{request.id}/approve"
    expect(response).to have_http_status(:forbidden)
    as :admin
    post "#{base}/changes/#{request.id}/approve"
    expect(response).to have_http_status(:forbidden)

    as :release_manager
    get "#{base}/changes/#{request.id}"
    expect(response.body).to include("12.5% on, 87.5% off")
    post "#{base}/changes/#{request.id}/approve", params: { note: "Looks right" }
    expect(request.reload).to have_attributes(state: "approved", reviewer: workspace.user(:release_manager), review_note: "Looks right")
    expect(config.reload.current_version.version_number).to eq(1)

    post "#{base}/changes/#{request.id}/apply"
    expect(config.reload.current_version).to have_attributes(version_number: 2, checksum: request.reload.proposed_checksum)
    post "#{base}/changes/#{request.id}/apply"
    expect(config.reload.current_version.version_number).to eq(2)
  end

  it "does not let an owner approve their own change either" do
    request = propose(role: :owner)
    post "#{base}/changes/#{request.id}/approve"
    expect(response).to have_http_status(:forbidden)
    expect(request.reload.state).to eq("pending")
  end

  it "keeps a draft private until it is submitted, and rejects with a note" do
    request = propose(intent: "draft")
    expect(request.state).to eq("draft")
    post "#{base}/changes/#{request.id}/submit"
    as :release_manager
    post "#{base}/changes/#{request.id}/reject", params: { note: "" }
    expect(request.reload.state).to eq("pending")
    post "#{base}/changes/#{request.id}/reject", params: { note: "Too fast" }
    expect(request.reload).to have_attributes(state: "rejected", review_note: "Too fast")
  end

  it "answers 409 and keeps what was typed when someone else saved first" do
    as :developer
    staging = workspace.config(flag, :staging)
    stale = staging.current_version_id
    workspace.configure(staging, enabled: true)

    patch "#{environment_path_for(workspace, :staging)}/flags/#{flag.key}/targeting", params: { base_version_id: stale, reason: "My careful reason",
      targeting: targeting(rules: { "0" => { name: "Typed rule", serve: "on", conditions: { "0" => { attribute: "plan", operator: "equals", value: "pro", value_type: "text" } } } }) }
    expect(response).to have_http_status(:conflict)
    expect(response.body).to include("Typed rule", "My careful reason")
    expect(staging.reload.current_version.version_number).to eq(2)
  end

  it "answers 409 when a toggle is based on an old page" do
    as :developer
    staging = workspace.config(flag, :staging)
    stale = staging.current_version_id
    workspace.configure(staging, enabled: true)
    post "#{environment_path_for(workspace, :staging)}/flags/#{flag.key}/toggle", params: { enabled: "true", base_version_id: stale }
    expect(response).to have_http_status(:conflict)
  end

  it "explains invalid targeting and saves nothing" do
    as :developer
    staging = workspace.config(flag, :staging)
    [ targeting(default_weights: { on: "50", off: "49" }), targeting(off_variation: "missing"), targeting(default_weights: { on: "33.333", off: "66.667" }),
      targeting(rules: { "0" => { name: "", serve: "on", conditions: {} } }) ].each do |values|
      patch "#{environment_path_for(workspace, :staging)}/flags/#{flag.key}/targeting", params: { base_version_id: staging.current_version_id, targeting: values }
      expect(response).to have_http_status(:unprocessable_content)
    end
    expect(staging.reload.current_version.version_number).to eq(1)
  end

  it "stops a flag at once with the kill switch and closes open work" do
    workspace.configure(config, enabled: true)
    request = propose
    as :release_manager
    post "#{flag_url}/kill", params: { reason: "" }
    expect(config.reload).to be_enabled
    post "#{flag_url}/kill", params: { reason: "Payments are failing" }
    expect(config.reload).not_to be_enabled
    expect(request.reload.state).to eq("stale")
    expect(AuditEvent.order(:id).where(action: "flag.killed").last || AuditEvent.where("action LIKE '%kill%'").last).to have_attributes(reason: "Payments are failing")
  end

  it "explains a rollback reason that is too long" do
    workspace.configure(config, enabled: true)
    as :developer
    post "#{flag_url}/rollback", params: { number: 1, base_version_id: config.current_version_id, reason: "x" * 1_000 }
    expect(response).to redirect_to("#{flag_url}/history")
    expect(flash[:alert]).to include("too long")
    expect(ChangeRequest.count).to eq(0)
  end

  it "plans, approves and runs a rollout step by step" do
    workspace.configure(config, enabled: true)
    as :developer
    post "#{base}/rollouts?flag=#{flag.key}", params: { variation: "on", base_version_id: config.current_version_id, reason: "Slowly", steps: { "0" => { percent: "10", time: "" }, "1" => { percent: "100", time: "" } } }
    plan = RolloutPlan.sole
    expect(plan.state).to eq("pending_approval")
    step = plan.next_step
    post "#{base}/rollouts/#{plan.id}/advance", params: { step_id: step.id }
    expect(response).to have_http_status(:forbidden)

    as :release_manager
    post "#{base}/rollouts/#{plan.id}/approve"
    2.times { post "#{base}/rollouts/#{plan.id}/advance", params: { step_id: step.id } }
    expect(config.reload.snapshot["default_weights"]).to eq("on" => 1_000, "off" => 9_000)
    expect(plan.reload.rollout_steps.map(&:state)).to eq(%w[applied pending])
    post "#{base}/rollouts/#{plan.id}/advance", params: { step_id: plan.next_step.id }
    expect(plan.reload.state).to eq("completed")
  end

  it "plans a rollout with a brake, shows what it sees and continues it after a stop" do
    workspace.configure(config, enabled: true)
    as :developer
    settings = { enabled: "true", max_increase: "1.5", min_outcomes: "100", action: "hold" }
    plan_it = ->(brake) { post "#{base}/rollouts?flag=#{flag.key}", params: { variation: "on", base_version_id: config.current_version_id, reason: "Slowly", brake: brake, steps: { "0" => { percent: "10" }, "1" => { percent: "50" } } } }
    [ { max_increase: "a lot" }, { max_increase: "1.555" }, { min_outcomes: "3" }, { min_outcomes: "1e3" }, { action: "explode" } ].each do |wrong|
      plan_it.call(settings.merge(wrong))
      expect(response).to have_http_status(:unprocessable_content), "accepted #{wrong}"
      expect(response.body).to include(ERB::Util.html_escape(wrong.values.first)) unless wrong.key?(:action)
    end
    plan_it.call(settings)
    plan = RolloutPlan.sole
    expect(plan).to have_attributes(brake_action: "hold", brake_max_increase: 150, brake_min_outcomes: 100, target_variation: "on")
    get "#{base}/rollouts/#{plan.id}"
    expect(response.body).to include("Automatic brake", "1.5 percentage points", "Starts with the first step")

    as :release_manager
    post "#{base}/rollouts/#{plan.id}/approve"
    post "#{base}/rollouts/#{plan.id}/advance", params: { step_id: plan.next_step.id }
    get "#{base}/rollouts/#{plan.id}"
    expect(response.body).to include("Collecting results", "hasn't reported any results")

    report(config, at: 2.minutes.from_now, on: [ 60, 40 ], off: [ 990, 10 ])
    travel 3.minutes
    post "#{base}/rollouts/#{plan.id}/advance", params: { step_id: plan.reload.next_step.id }
    follow_redirect!
    expect(response.body).to include("The step did not run", "Stopped by brake", "40 of 100 results", "Continue rollout")
    expect(config.reload.snapshot["default_weights"]["on"]).to eq(1_000)
    [ base, "#{base}/releases", "#{base}/flags/#{flag.key}" ].each do |page|
      get page
      expect(response.body).to include("Stopped by brake").or include("The automatic brake stopped the rollout")
    end

    as :developer
    post "#{base}/rollouts/#{plan.id}/resume", params: { reason: "Fixed" }
    expect(response).to have_http_status(:forbidden)
    as :release_manager
    post "#{base}/rollouts/#{plan.id}/resume", params: { reason: "" }
    expect(plan.reload).to be_paused
    post "#{base}/rollouts/#{plan.id}/resume", params: { reason: "Fixed" }
    expect(plan.reload).to be_active
  end

  it "suggests a brake only where the app reports results" do
    workspace.configure(config, enabled: true)
    as :developer
    ticked = -> { Nokogiri::HTML(response.body).at_css("#brake_enabled")["checked"].present? }
    get "#{base}/rollouts/new?flag=#{flag.key}"
    expect(ticked.call).to be(false)
    report(config, on: [ 1, 0 ])
    get "#{base}/rollouts/new?flag=#{flag.key}"
    expect(ticked.call).to be(true)
  end

  it "marks configuration changes on the flag's own chart only" do
    workspace.configure(config, enabled: true)
    EvaluationBucket.increment!([ { flag_config_id: config.id, bucket_start: Time.current.utc.beginning_of_hour, variant_key: "off", reason: "DEFAULT", count: 5, error_count: 0, latency_sum_ms: 1 } ])
    as :viewer
    get "#{flag_url}/analytics"
    page = Nokogiri::HTML(response.body)
    expect(page.css(".plot line.plot-change").size).to eq(2)
    expect(page.at_css("table").text).to include("Approved change, version 2", "Created, version 1")
    get "#{base}/analytics"
    expect(Nokogiri::HTML(response.body).css(".plot-change")).to be_empty
  end

  it "refuses a plan with steps that go down or times that can't be read" do
    workspace.configure(config, enabled: true)
    as :developer
    [ { "0" => { percent: "50" }, "1" => { percent: "10" } }, { "0" => { percent: "10", time: "tomorrow" } }, { "0" => { percent: "101" } }, {} ].each do |steps|
      post "#{base}/rollouts?flag=#{flag.key}", params: { variation: "on", base_version_id: config.current_version_id, reason: "Slowly", steps: steps }
      expect(response).to have_http_status(:unprocessable_content), "accepted #{steps}"
    end
    expect(RolloutPlan.count).to eq(0)
  end

  it "rolls back directly in staging and through review in production" do
    staging = workspace.config(flag, :staging)
    workspace.configure(staging, enabled: true)
    as :qa
    post "#{environment_path_for(workspace, :staging)}/flags/#{flag.key}/rollback", params: { number: 1, base_version_id: staging.current_version_id }
    expect(staging.reload.current_version).to have_attributes(version_number: 3, change_kind: "rollback")
    expect(staging.snapshot["enabled"]).to be(false)

    workspace.configure(config, enabled: true)
    as :developer
    post "#{flag_url}/rollback", params: { number: 1, base_version_id: config.current_version_id, reason: "Go back" }
    expect(ChangeRequest.sole).to have_attributes(kind: "rollback", state: "pending")
    expect(config.reload).to be_enabled
  end

  it "archives a flag only when its key is typed and production no longer uses it" do
    as :developer
    post "#{flag_url}/archive", params: { confirmation: "wrong" }
    expect(flag.reload).not_to be_archived
    workspace.configure(config, enabled: true)
    post "#{flag_url}/archive", params: { confirmation: flag.key }
    expect(flag.reload).not_to be_archived
    workspace.configure(config, enabled: false)
    post "#{flag_url}/archive", params: { confirmation: flag.key }
    expect(flag.reload).to be_archived
    post "#{flag_url}/restore"
    expect(flag.reload).not_to be_archived
  end
end
