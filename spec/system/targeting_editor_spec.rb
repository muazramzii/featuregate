require "rails_helper"

RSpec.describe "Targeting editor" do
  let(:workspace) { TestWorkspace.new }
  let(:flag) { workspace.flag }
  let(:config) { workspace.config(flag, :staging) }

  def open_editor
    visit "#{environment_path_for(workspace, :staging)}/flags/#{flag.key}/targeting"
  end

  def rule_names = all("input[name$='[name]']").map(&:value)

  it "builds, orders and tests rules before saving them" do
    workspace.segment
    flag
    as(workspace.user(:developer)) do
      open_editor
      select "On: rules and default apply", from: "This flag is"

      click_button "Add rule"
      fill_in "Rule 1", with: "Paying in Malaysia"
      fill_in "Attribute", with: "plan"
      fill_in "Value", with: "pro"
      click_button "Add condition"
      within(all("li[data-controller='condition']").last) do
        fill_in "Attribute", with: "country"
        select "is one of", from: "Comparison"
        fill_in "Values, one per line", with: "MY\nSG"
      end
      select "on", from: "Serve"

      click_button "Add rule"
      fill_in "Rule 2", with: "Beta testers"
      within(all("li[data-controller='condition']").last) { select "is in segment", from: "Comparison" }
      all("select[name$='[serve]']").last.select("Split by percentage")
      expect(rule_names).to eq([ "Paying in Malaysia", "Beta testers" ])
      all("button[aria-label='Move this rule up']").last.click
      expect(rule_names).to eq([ "Beta testers", "Paying in Malaysia" ])

      fill_in "Context (JSON)", with: '{"targeting_key":"user-1","plan":"pro","country":"MY"}'
      click_button "Test"
      within("turbo-frame#preview_result") { expect(page).to have_text("TARGET_MATCH") }
      expect(config.reload.current_version.version_number).to eq(1)

      fill_in "Context (JSON)", with: "not json"
      click_button "Test"
      within("turbo-frame#preview_result") { expect(page).to have_no_text("TARGET_MATCH") }

      click_button "Save and serve now"
      expect(page).to have_text("Saved as version 2")
    end
    rules = config.reload.snapshot["rules"]
    expect(rules.pluck("name")).to eq([ "Beta testers", "Paying in Malaysia" ])
    expect(rules.last["conditions"].map { |condition| condition.values_at("attribute", "operator", "value") }).to eq([ [ "plan", "equals", "pro" ], [ "country", "in", %w[MY SG] ] ])
  end

  it "shows the total while percentages are typed and splits them evenly" do
    flag
    as(workspace.user(:developer)) do
      open_editor
      choose "Split by percentage"
      fill_in "default_weight_on", with: "33.33"
      fill_in "default_weight_off", with: "60"
      expect(find("[data-weights-target='total']", match: :first)).to have_text("93.33")
      click_button "Split evenly", match: :first
      expect(find_field("default_weight_on").value).to eq("50")
      expect(find_field("default_weight_off").value).to eq("50")
    end
  end

  it "works without a mouse" do
    workspace.configure(config, enabled: true)
    as(workspace.user(:developer)) do
      open_editor
      find("body").send_keys(:tab)
      expect(evaluate_script("document.activeElement.textContent")).to eq("Skip to content")
      find_button("Turn off").send_keys(:enter)
      expect(page).to have_css("dialog[open]")
      expect(evaluate_script("document.querySelector('dialog[open]').contains(document.activeElement)")).to be(true)
      find("dialog[open]").send_keys(:escape)
      expect(page).to have_no_css("dialog[open]")
      expect(evaluate_script("document.activeElement.textContent.trim()")).to eq("Turn off")
    end
  end
end
