require "rails_helper"

RSpec.describe "First steps in the browser" do
  let(:password) { attributes_for(:user)[:password] }

  it "goes from sign-up to a flag that an app can read" do
    visit "/"
    click_link "Create an account"
    fill_in "Your name", with: "Farah Lim"
    fill_in "Email", with: "farah@example.test"
    fill_in "Password", with: password
    fill_in "Repeat the password", with: password
    click_button "Create account"

    fill_in "Workspace name", with: "Rimba Works"
    fill_in "First project", with: "Web shop"
    click_button "Create workspace"
    expect(page).to have_text("Workspace created")

    visit "/w/rimba-works/p/web-shop/staging/flags/new"
    fill_in "Key", with: "new-checkout"
    fill_in "Name", with: "New checkout"
    click_button "Create flag"
    expect(page).to have_text("It is switched off in every environment")

    click_link "API Keys"
    click_link "New key", match: :first
    fill_in "Name", with: "Web server"
    click_button "Create key"
    token = page.find("input[readonly]").value
    expect(evaluate(token, "new-checkout")).to include("value" => false, "reason" => "OFF")

    click_link "Feature Flags"
    click_link "new-checkout"
    in_dialog("Turn on") { click_button "Turn on" }
    expect(page).to have_text("new-checkout is now on in Staging")

    click_link "Targeting"
    select "on", from: "Default variation"
    click_button "Save and serve now"
    expect(page).to have_text("Saved as version 3")
    expect(evaluate(token, "new-checkout")).to include("value" => true, "reason" => "DEFAULT", "version" => 3)
  end

  it "invites a colleague, who joins with the chosen role" do
    workspace = TestWorkspace.new
    link = nil
    as(workspace.user(:owner)) do
      visit "/w/#{workspace.organization.slug}/members"
      in_dialog("Invite someone") do
        fill_in "Email", with: "new.colleague@example.test"
        select "QA", from: "Role"
        click_button "Create invitation"
      end
      expect(page).to have_text("Invitation created")
      link = find_field("Invitation link").value
    end

    visit URI(link).request_uri
    click_link "Create an account"
    fill_in "Your name", with: "New Colleague"
    fill_in "Email", with: "new.colleague@example.test"
    fill_in "Password", with: password
    fill_in "Repeat the password", with: password
    click_button "Create account"
    click_button "Join #{workspace.organization.name}"
    expect(page).to have_text("You joined #{workspace.organization.name}")
    find("summary[aria-label='Account: New Colleague']").click
    expect(page).to have_text("QA")
  end

  it "creates a flag with typed variations" do
    workspace = TestWorkspace.new
    as(workspace.user(:developer)) do
      visit "#{environment_path_for(workspace, :staging)}/flags/new"
      expect(page).to have_no_button("Add variation")
      fill_in "Key", with: "page-size"
      fill_in "Name", with: "Page size"
      select "Number", from: "Type"
      click_button "Add variation"
      keys, values = %w[key value].map { |field| all("input[name$='[#{field}]'], textarea[name$='[#{field}]']", minimum: 3).to_a.last(3) }
      { "large" => "50", "medium" => "30", "small" => "10" }.each_with_index do |(key, value), index|
        keys[index].set(key)
        values[index].set(value)
      end
      click_button "Create flag"
      expect(page).to have_text("Flag created")
    end
    expect(workspace.project.feature_flags.sole.flag_variations.to_h { |variation| [ variation.key, variation.value ] }).to eq("large" => 50, "medium" => 30, "small" => 10)
  end
end
