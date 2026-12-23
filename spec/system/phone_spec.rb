require "rails_helper"

RSpec.describe "On a phone" do
  include_context "with the demo workspace"

  it "fits every page without sideways scrolling and opens the navigation" do
    visit "/profile"
    page.driver.browser.page.command("Emulation.setDeviceMetricsOverride", width: 390, height: 844, deviceScaleFactor: 2, mobile: true)
    wide = pages.filter_map do |path|
      visit path
      expect(page).to have_css("h1")
      width = evaluate_script("document.documentElement.scrollWidth")
      "#{path}: #{width}px" if width != 390
    end
    expect(wide).to eq([])

    visit pages.first
    click_button "Open navigation"
    within("dialog[open]") { click_link "Segments" }
    expect(page).to have_css("h1", text: "Segments")
  end
end
