require Rails.root.join("db/seeds/demo_workspace")

# Loads the real demo data and opens every dashboard page as one role. There is
# one spec file per role so that bin/test can run them side by side.
RSpec.shared_examples "every dashboard page opens" do |role_name|
  before do
    allow($stdout).to receive(:puts)
    DemoWorkspace.new.call
    sign_in organization.memberships.find_by!(role: role_name).user
  end

  let(:organization) { Organization.find_by!(slug: "meranti-labs") }
  let(:project) { organization.projects.find_by!(key: "storefront") }

  # The owner opens every flag. The others open one flag of each kind: rules with
  # an active rollout, a split, a pending request, a pending rollout, a rollout
  # stopped by its brake, and archived.
  let(:flags) do
    keys = %w[new-checkout checkout-button search-ranking saved-carts address-autofill new-product-page]
    role_name == "owner" ? project.feature_flags : project.feature_flags.where(key: keys)
  end

  def workspace_paths
    base = "/w/meranti-labs"
    [ base, "#{base}/projects", "#{base}/members", "#{base}/audit-log", "#{base}/settings", "/profile" ] + DocsController::PAGES.keys.map { |page| "#{base}/docs/#{page}" }
  end

  def environment_paths(environment)
    root = "/w/meranti-labs/p/storefront/#{environment.key}"
    pages = [ root, "#{root}/flags", "#{root}/segments", "#{root}/analytics", "#{root}/analytics?range=30d", "#{root}/api-keys" ]
    pages += ReleasesController::VIEWS.keys.map { |view| "#{root}/releases?view=#{view}" }
    flags.each { |flag| pages += [ "", "/targeting", "/variations", "/history", "/history/1", "/analytics", "/copy" ].map { |tab| "#{root}/flags/#{flag.key}#{tab}" } }
    pages += project.segments.map { |segment| "#{root}/segments/#{segment.key}" }
    { ChangeRequest => "changes", RolloutPlan => "rollouts" }.each do |model, path|
      pages += model.joins(:flag_config).where(flag_configs: { environment_id: environment.id }).map { |record| "#{root}/#{path}/#{record.id}" }
    end
    pages
  end

  # Returns nil for a page that works, so one run lists every broken page.
  def problem_on(path)
    get path
    follow_redirect! while response.redirect?
    "#{path}: status #{response.status}" unless response.status == 200
  rescue StandardError => error
    "#{path}: #{error.message.lines.first.strip} (#{Array(error.backtrace).find { |line| line.include?('/app/') }&.split('/app/')&.last})"
  end

  it "answers 200 on every page in every environment" do
    problems = (workspace_paths + project.environments.flat_map { |environment| environment_paths(environment) }).filter_map { |path| problem_on(path) }
    expect(problems).to eq([]), "#{problems.size} broken pages\n#{problems.uniq { |text| text.split(': ', 2).last }.first(25).join("\n")}"
  end
end
