require "rails_helper"

RSpec.describe "Releasing to production in the browser" do
  let(:workspace) { TestWorkspace.new }
  let(:flag) { workspace.flag }
  let(:config) { workspace.config(flag, :production) }
  let(:base) { environment_path_for(workspace, :production) }
  let(:developer) { workspace.user(:developer) }
  let(:manager) { workspace.user(:release_manager) }

  it "takes a change through review by a second person, then a kill switch and a reviewed rollback" do
    _, token = workspace.api_key
    flag
    as(developer) do
      visit "#{base}/flags/#{flag.key}/targeting"
      select "On: rules and default apply", from: "This flag is"
      select "on", from: "Default variation"
      fill_in "Why this change?", with: "Tested in staging for a week"
      click_button "Submit for review"
      expect(page).to have_text("Waiting for an owner or release manager other than you")
      expect(page).to have_no_button("Approve")
    end
    expect(evaluate(token, flag.key)).to include("value" => false, "version" => 1)

    as(manager) do
      visit base
      click_link flag.key, match: :first
      visit "#{base}/releases"
      click_link flag.key, match: :first
      expect(page).to have_text("Tested in staging for a week")
      in_dialog("Approve") { click_button "Approve change" }
      expect(page).to have_text("Approved")
      expect(config.reload.current_version.version_number).to eq(1)
      in_dialog("Apply to Production") { click_button "Apply now" }
      expect(page).to have_link("Applied as version 2")
      expect(evaluate(token, flag.key)).to include("value" => true, "version" => 2)

      visit "#{base}/flags/#{flag.key}"
      in_dialog("Kill switch") do
        fill_in "What went wrong?", with: "Orders are failing"
        click_button "Turn off now"
      end
      expect(page).to have_text("#{flag.key} is off in Production as of version 3")
      expect(evaluate(token, flag.key)).to include("value" => false, "reason" => "OFF", "version" => 3)
    end

    as(developer) do
      visit "#{base}/flags/#{flag.key}/history"
      click_link "Version 2"
      in_dialog("Go back to this version") { click_button "Submit rollback for review" }
      expect(page).to have_text("Rollback submitted for review")
    end
    expect(evaluate(token, flag.key)).to include("version" => 3)

    as(manager) do
      visit "/w/#{workspace.organization.slug}/audit-log"
      expect(page).to have_text("Orders are failing")
    end
  end

  it "runs an approved rollout step by step and stops when it is cancelled" do
    workspace.configure(config, enabled: true)
    as(developer) do
      visit "#{base}/rollouts/new?flag=#{flag.key}"
      select "on", from: "Variation to roll out"
      click_button "Add step" while all("input[name$='[percent]']").size < 3
      all("input[name$='[percent]']").zip([ 10, 50, 100 ]) { |field, percent| field.set(percent) }
      click_button "Remove this step", match: :first while all("input[name$='[percent]']").size > 3
      fill_in "Why this rollout?", with: "Slowly, to watch the error rate"
      click_button "Submit for review"
      expect(page).to have_text("Rollout submitted for review")
    end

    as(manager) do
      visit "#{base}/releases"
      click_link flag.key, match: :first
      in_dialog("Approve") { click_button "Approve rollout" }
      in_dialog("Go to 10% now") { click_button "Run step 1" }
      expect(page).to have_text("Serving now: 10% on, 90% off")
      in_dialog("Go to 50% now") { click_button "Run step 2" }
      expect(page).to have_text("Serving now: 50% on, 50% off")
      in_dialog("Cancel rollout") { click_button "Cancel rollout" }
      expect(page).to have_text("Did not run")
    end
    expect(config.reload.snapshot["default_weights"]).to eq("on" => 5_000, "off" => 5_000)
  end

  it "keeps the typed changes when someone else saved first" do
    staging = workspace.config(flag, :staging)
    as(developer) do
      visit "#{environment_path_for(workspace, :staging)}/flags/#{flag.key}/targeting"
      select "On: rules and default apply", from: "This flag is"
      fill_in "Why this change? (optional)", with: "My careful reason"
      workspace.configure(staging, enabled: true, default_variation: "on")
      click_button "Save and serve now"
      expect(page).to have_field("Why this change? (optional)", with: "My careful reason")
      expect(staging.reload.current_version.version_number).to eq(2)
    end
  end
end
