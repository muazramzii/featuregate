require "rails_helper"
require Rails.root.join("db/seeds/demo_workspace")

RSpec.describe "Signing in to a public demo" do
  let(:contrast) { Rails.root.join("spec/support/contrast.js").read }

  before do
    allow($stdout).to receive(:puts)
    allow(Demo).to receive(:public?).and_return(true)
    DemoWorkspace.new.call
  end

  it "offers all six people, reads well on a phone and signs in with one press" do
    visit "/sign-in"
    page.driver.browser.page.command("Emulation.setDeviceMetricsOverride", width: 390, height: 844, deviceScaleFactor: 2, mobile: true)
    within("section", text: "Try a demo account") do
      expect(all("li", count: 6).map { |row| row.text[/\A[^,]+/] }).to eq([ "Priya Nair", "Mei Lin Wong", "Aisyah Rahman", "Daniel Tan", "Hafiz Osman", "Tom Becker" ])
      expect(page).to have_text(Demo::DEVELOPMENT_PASSWORD)
    end
    expect(evaluate_script("document.documentElement.scrollWidth")).to eq(390)
    expect(evaluate_script(contrast)).to eq([])

    click_button "Sign in as Mei Lin Wong"
    expect(page).to have_css("summary[aria-label='Account: Mei Lin Wong']", visible: :all)
    expect(page).to have_css("h1", text: "Storefront overview")
  end

  it "still takes a typed address and password" do
    visit "/sign-in"
    fill_in "Email", with: "tom@meranti.example"
    fill_in "Password", with: Demo::DEVELOPMENT_PASSWORD
    find_field("Password").send_keys(:enter)
    expect(page).to have_css("summary[aria-label='Account: Tom Becker']")
  end
end
