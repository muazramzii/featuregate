require Rails.root.join("db/seeds/demo_workspace")

# Shared by the appearance specs, which are separate files so that bin/test can
# run them side by side.
RSpec.shared_context "with the demo workspace" do
  let(:pages) do
    production = "/w/meranti-labs/p/storefront/production"
    flag = "#{production}/flags/new-checkout"
    [ production, "#{production}/flags", "#{production}/flags/new", flag, "#{flag}/targeting", "#{flag}/variations", "#{flag}/history", "#{flag}/history/2", "#{flag}/analytics", "#{flag}/copy",
      "#{production}/flags/checkout-button/targeting", "#{production}/segments", "#{production}/segments/beta-testers", "#{production}/segments/new", "#{production}/releases",
      "#{production}/changes/#{ChangeRequest.last.id}", *RolloutPlan.where(state: %w[active paused], flag_config: FlagConfig.where(environment: Environment.where(production: true))).ids.map { |id| "#{production}/rollouts/#{id}" },
      "#{production}/rollouts/new?flag=express-shipping", "#{production}/analytics",
      "#{production}/api-keys", "/w/meranti-labs/projects", "/w/meranti-labs/projects/storefront/edit", "/w/meranti-labs/audit-log", "/w/meranti-labs/members", "/w/meranti-labs/settings",
      "/w/meranti-labs/docs/api", "/w/meranti-labs/docs/sdks", "/profile" ]
  end
  let(:owner) { User.find_by!(email: "aisyah@meranti.example") }

  before do
    allow($stdout).to receive(:puts)
    DemoWorkspace.new.call
    sign_in owner
  end
end

RSpec.shared_examples "a readable theme" do |theme|
  include_context "with the demo workspace"

  let(:contrast) { Rails.root.join("spec/support/contrast.js").read }
  let(:nameless_controls) { <<~JS }
    [...document.querySelectorAll("button, a[href], input:not([type=hidden]), select, textarea, summary")]
      .filter(element => element.checkVisibility())
      .filter(element => !(element.getAttribute("aria-label") || element.labels?.length || element.innerText.trim() || element.value && element.type === "submit"))
      .map(element => `no name: ${element.outerHTML.slice(0, 120)}`)
  JS

  it "has enough contrast, one main heading and a name on every control" do
    owner.update!(theme: theme)
    problems = pages.flat_map do |path|
      visit path
      expect(page).to have_css("html[data-theme='#{theme}'] h1", count: 1)
      (evaluate_script(contrast) + evaluate_script(nameless_controls)).map { |problem| "#{path}: #{problem}" }
    end
    expect(problems.uniq).to eq([])

    # The checks themselves have to notice a page that fails them.
    execute_script("document.querySelector('h1').style.color = getComputedStyle(document.body).backgroundColor; document.querySelector('main, body').append(document.createElement('button'))")
    expect(evaluate_script(contrast).size).to eq(1)
    expect(evaluate_script(nameless_controls).size).to eq(1)
  end
end
