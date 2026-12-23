require "rails_helper"

RSpec.describe "Copying a flag between environments over HTTP" do
  let(:workspace) { TestWorkspace.new }
  let(:flag) { workspace.flag }
  let(:staging) { workspace.config(flag, :staging) }
  let(:production) { workspace.config(flag, :production) }
  let(:tester) { rule("Test accounts", condition("targeting_key", "in", %w[qa-1]), { "variation" => "on" }) }
  let(:beta) { rule("Beta", condition("plan", "equals", "beta"), { "variation" => "on" }) }

  before { workspace.configure(staging, enabled: true, default_variation: "on", rules: [ tester, beta ]) }

  def as(role) = sign_in(workspace.user(role))

  def url(environment = :production) = "#{environment_path_for(workspace, environment)}/flags/#{flag.key}/copy"

  def submit(picks, environment: :production, from: "staging", source: staging, target: production, **overrides)
    post url(environment), params: { from: from, copy: picks, reason: "Tested for a week", source_version_id: source.reload.current_version_id, base_version_id: target.reload.current_version_id, **overrides }
  end

  def ticked = Nokogiri::HTML(response.body).css("input[name='copy[]'][checked]").pluck("value")

  it "shows the differences and submits the ticked ones for review" do
    as :developer
    get "#{environment_path_for(workspace, :staging)}/flags/#{flag.key}"
    expect(response.body).to include("Copy to Production")
    get url, params: { from: "staging" }
    expect(ticked).to eq(%w[default rule:test-accounts rule:beta])
    expect(response.body).to include("Not ticked for you, because this turns the flag on in Production")

    submit %w[rule:beta]
    request = ChangeRequest.sole
    expect(response).to redirect_to("#{environment_path_for(workspace, :production)}/changes/#{request.id}")
    expect(request.proposed_snapshot).to include("rules" => [ beta ], "enabled" => false, "default_variation" => "off")
    expect(production.reload.current_version.version_number).to eq(1)

    as :release_manager
    get response.location
    expect(response.body).to include("Copied from", "Staging version 2")
    expect(response.body).not_to include("has changed since")
    get "#{environment_path_for(workspace, :production)}/releases"
    expect(response.body).to include("Change copied from Staging")
    workspace.configure(staging, rules: [ beta ])
    get "#{environment_path_for(workspace, :production)}/changes/#{request.id}"
    expect(response.body).to include("Staging has changed since")

    %w[approve apply].each { |action| post "#{environment_path_for(workspace, :production)}/changes/#{request.id}/#{action}" }
    get "#{environment_path_for(workspace, :production)}/flags/#{flag.key}/history/2"
    expect(response.body).to include("Copied from", "Staging version 2")
  end

  it "goes live at once outside production" do
    as :developer
    development = workspace.config(flag, :development)
    submit %w[state rule:beta], environment: :development, target: development
    expect(development.reload).to be_enabled
    expect(development.current_version).to have_attributes(change_kind: "copy", reason: "Copied from Staging version 2: Tested for a week")
    get "#{environment_path_for(workspace, :development)}/flags/#{flag.key}/history"
    expect(response.body).to include("Copied from another environment")
  end

  it "answers 409 with the current differences when either side moved, and keeps the reason and the ticks" do
    as :developer
    seen = staging.current_version_id
    workspace.configure(staging, rules: [ beta.merge("serve" => { "variation" => "off" }) ])
    submit %w[rule:beta], source_version_id: seen
    expect(response).to have_http_status(:conflict)
    expect(response.body).to include("changed while the page was open", "Tested for a week", "serve off")
    expect(ticked).to eq(%w[rule:beta])
    expect(ChangeRequest.count).to eq(0)
  end

  it "explains what is missing and never fails on odd input" do
    as :developer
    submit []
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("Tick at least one difference")
    submit %w[rule:beta], reason: ""
    expect(response.body).to include("Reason can&#39;t be blank")
    [ { copy: "state" }, { copy: { a: 1 } }, { copy: [ { a: 1 } ] }, { source_version_id: "x" }, { base_version_id: [ 1 ] } ].each do |odd|
      submit %w[rule:unknown], **odd
      expect(response.status).to be_in([ 409, 422 ]), "#{odd}: #{response.status}"
    end
    expect(ChangeRequest.count).to eq(0)
  end

  it "compares with the environment before this one, unless told otherwise" do
    as :viewer
    { production: "Staging", staging: "Development", development: "Staging" }.each do |environment, source|
      [ {}, { from: "nowhere" }, { from: environment.to_s } ].each do |params|
        get url(environment), params: params
        expect(response.body).to include("#{source} compared with #{environment.to_s.capitalize}")
      end
    end
    get url, params: { from: "development" }
    expect(response.body).to include("Nothing to copy")
  end

  it "lets a viewer compare but not copy" do
    as :viewer
    get url
    expect(response.body).to include("Your role can&#39;t change Production.")
    expect(response.body).not_to include('name="copy[]"')
    submit %w[rule:beta]
    expect(response).to have_http_status(:forbidden)
  end

  it "does not change an archived flag" do
    Flags::Lifecycle.new(flag, workspace.member(:owner)).archive!(confirmation: flag.key)
    as :developer
    get url
    expect(response.body).to include("An archived flag can&#39;t be changed")
    submit %w[rule:beta]
    expect(response).to have_http_status(:unprocessable_content)
    expect(ChangeRequest.count).to eq(0)
  end

  it "stays inside the workspace and the project" do
    other = TestWorkspace.new
    foreign = other.flag(key: "foreign")
    as :developer
    get "#{environment_path_for(other, :production)}/flags/#{foreign.key}/copy"
    expect(response).to have_http_status(:not_found)
    get "#{environment_path_for(workspace, :production)}/flags/#{foreign.key}/copy"
    expect(response).to have_http_status(:not_found)

    theirs = other.config(foreign, :staging)
    submit %w[rule:beta], source_version_id: theirs.current_version_id
    expect(response).to have_http_status(:conflict)
  end
end
