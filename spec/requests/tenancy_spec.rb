require "rails_helper"

# Two complete workspaces. Every route is tried with the other one's records.
RSpec.describe "Tenant isolation" do
  let(:mine) { TestWorkspace.new }
  let(:theirs) { TestWorkspace.new }
  let(:me) { mine.user(:owner) }

  let(:their_flag) { theirs.flag(key: "their-flag", value_type: "string", variations: [ { key: "a", name: "A", value: "a" }, { key: "b", name: "B", value: "b" } ]) }
  let(:their_config) { theirs.config(their_flag, :production) }
  let(:their_records) do
    segment = theirs.segment
    theirs.configure(their_config, enabled: true)
    request = Releases::ChangeRequestWorkflow.propose!(config: their_config, membership: theirs.member(:developer), base_version_id: their_config.current_version_id, reason: "Theirs") { |snapshot| snapshot.merge("enabled" => false) }
    plan_config = theirs.configure(theirs.config(theirs.flag(key: "their-rollout"), :production), enabled: true)
    plan = Releases::RolloutWorkflow.create!(config: plan_config, membership: theirs.member(:developer), base_version_id: plan_config.current_version_id, variation: "on",
      steps: [ Releases::RolloutWorkflow::StepInput.new(basis_points: 10_000, scheduled_at: nil) ], reason: "Theirs")
    invitation, = Workspaces::Members.new(theirs.member(:owner)).invite!(email: "someone@example.com", role: "viewer")
    { segment: segment, request: request, plan: plan, key: theirs.api_key.first, invitation: invitation, member: theirs.member(:viewer) }
  end

  # Everything under /w/:org_slug, with each path parameter filled in.
  def scoped_routes(slug:, project_key:)
    records = their_records
    ids = { "change_requests" => records[:request].id, "rollout_plans" => records[:plan].id, "api_keys" => records[:key].id, "invitations" => records[:invitation].id, "members" => records[:member].id }
    Rails.application.routes.routes.filter_map do |route|
      next unless route.path.spec.to_s.start_with?("/w/:org_slug")

      controller = route.defaults[:controller]
      path = route.path.spec.to_s.delete_suffix("(.:format)")
      values = { "org_slug" => slug, "project_key" => project_key, "env_key" => "production", "variation_key" => "a", "number" => "1", "page" => "quickstart", "id" => ids[controller], "flag_key" => their_flag.key,
        "key" => { "flags" => their_flag.key, "segments" => records[:segment].key, "projects" => project_key }[controller] }
      [ route.verb.downcase, path.gsub(/:(\w+)/) { values.fetch(Regexp.last_match(1)) } ]
    end.uniq
  end

  def state_of_theirs
    [ FlagVersion, ChangeRequest, RolloutPlan, RolloutStep, Segment, SegmentVersion, ApiKey, Membership, Invitation, Project, Environment, AuditEvent, FeatureFlag, FlagVariation ].to_h { |model| [ model.name, model.order(:id).map(&:attributes) ] }
  end

  before { sign_in me }

  it "answers 404 on every route of a workspace I don't belong to, and changes nothing" do
    routes = scoped_routes(slug: theirs.organization.slug, project_key: theirs.project.key)
    before = state_of_theirs
    expect(routes.size).to be > 60

    leaks = routes.filter_map do |verb, path|
      public_send(verb, path, params: { reason: "Trying", confirmation: "x" })
      "#{verb} #{path}: #{response.status}" unless response.status == 404
    end
    expect(leaks).to eq([])
    expect(state_of_theirs).to eq(before)
  end

  it "opens the same pages for one of their own members" do
    sign_in theirs.user(:owner)
    missing = scoped_routes(slug: theirs.organization.slug, project_key: theirs.project.key).filter_map do |verb, path|
      next unless verb == "get"

      get path
      "#{path}: #{response.status}" if response.status == 404
    end
    expect(missing).to eq([ "/w/#{theirs.organization.slug}/p/#{theirs.project.key}/production/rollouts/new: 404" ])
  end

  it "answers 404 for their records addressed through my own workspace and project" do
    mine.flag
    routes = scoped_routes(slug: mine.organization.slug, project_key: mine.project.key).select { |_, path| path.match?(%r{/(\d+)(/|$)|their-flag|beta-testers}) }
    before = state_of_theirs
    expect(routes.size).to be > 30

    leaks = routes.filter_map do |verb, path|
      public_send(verb, path, params: { reason: "Trying" })
      "#{verb} #{path}: #{response.status}" unless response.status == 404
    end
    expect(leaks).to eq([])
    expect(state_of_theirs).to eq(before)
  end

  it "does not tell whether a workspace exists" do
    get workspace_path_for(theirs)
    existing = response.body.gsub(/nonce="[^"]+"|content="[^"]+"/, "")
    get "/w/no-such-workspace"
    expect(response).to have_http_status(:not_found)
    expect(response.body.gsub(/nonce="[^"]+"|content="[^"]+"/, "")).to eq(existing)
  end

  it "refuses their segments and users inside my own forms" do
    flag = mine.flag
    config = mine.config(flag, :staging)
    pinned = their_records[:segment].latest_version

    patch "#{environment_path_for(mine, :staging)}/flags/#{flag.key}/targeting", params: { base_version_id: config.current_version_id, targeting: {
      enabled: "true", off_variation: "off", default_variation: "off", default_mode: "single",
      rules: { "0" => { name: "Stolen segment", serve: "on", conditions: { "0" => { operator: "in_segment", segment_version_id: pinned.id } } } } } }
    expect(response).to have_http_status(:unprocessable_content)
    expect(config.reload.current_version.version_number).to eq(1)

    patch "#{environment_path_for(mine, :staging)}/flags/#{flag.key}", params: { flag: { name: "Mine", owner_id: theirs.user(:owner).id, lifecycle: "active" } }
    expect(response).to have_http_status(:unprocessable_content)
    expect(flag.reload.owner_id).not_to eq(theirs.user(:owner).id)
  end

  it "keeps their flags, people and events out of my pages" do
    their_records
    mine.flag
    pages = %w[members audit-log projects settings].map { |page| "#{workspace_path_for(mine)}/#{page}" } +
      %w[flags segments releases analytics api-keys].map { |page| "#{environment_path_for(mine, :production)}/#{page}" }
    pages.each do |path|
      get path
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("their-flag")
      expect(response.body).not_to include(theirs.organization.name)
      expect(response.body).not_to include(ERB::Util.h(theirs.user(:owner).email))
    end
  end

  it "stops working for someone as soon as they are removed" do
    sign_in mine.user(:developer)
    get "#{environment_path_for(mine, :staging)}/flags"
    expect(response).to have_http_status(:ok)
    Workspaces::Members.new(mine.member(:owner)).remove!(mine.member(:developer))
    get "#{environment_path_for(mine, :staging)}/flags"
    expect(response).to have_http_status(:not_found)
  end
end
