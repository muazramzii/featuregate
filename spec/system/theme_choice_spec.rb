require "rails_helper"

RSpec.describe "Choosing a theme" do
  it "applies at once and is remembered" do
    workspace = TestWorkspace.new
    user = workspace.user(:viewer)
    sign_in user
    visit "/w/#{workspace.organization.slug}/projects"
    find("summary[aria-label^='Account']").click
    click_button "Dark theme"
    expect(page).to have_css("html[data-theme='dark']")
    expect(page).to have_css("button[aria-pressed='true']", text: "Dark theme")
    Timeout.timeout(5) { sleep 0.05 until user.reload.theme == "dark" }
    visit "/profile"
    expect(page).to have_css("html[data-theme='dark']")
  end
end
