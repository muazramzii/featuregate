require "rails_helper"

RSpec.describe "Live updates" do
  it "refreshes an open page and leaves a dialog somebody is typing in alone" do
    workspace = TestWorkspace.new
    flag = workspace.flag
    config = workspace.configure(workspace.config(flag, :production), enabled: true)
    as(workspace.user(:release_manager)) do
      visit "#{environment_path_for(workspace, :production)}/flags/#{flag.key}"
      expect(page).to have_css("turbo-cable-stream-source[connected]", visible: :all)
      expect(page).to have_text("Version 2")
      click_button "Kill switch"
      fill_in "What went wrong?", with: "Half a sentence"

      perform_enqueued_jobs { workspace.configure(config, default_variation: "on") }
      expect(page).to have_text("Version 3")
      expect(page).to have_field("What went wrong?", with: "Half a sentence")
      within("dialog[open]") { click_button "Cancel" }
      expect(page).to have_no_css("dialog[open]")
      click_link "History"
      expect(page).to have_link("Version 3")
    end
  end
end
