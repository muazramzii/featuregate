# Takes the README screenshots from a running copy of the demo workspace.
#
#   docker compose exec web bundle exec ruby script/screenshots.rb
#
# Nothing is drawn or edited: each file is what a headless Chromium shows for a
# signed-in demo account.
require "ferrum"
require "fileutils"

BASE_URL = ENV.fetch("SCREENSHOT_URL", "http://localhost:3000")
OUTPUT = ENV.fetch("SCREENSHOT_DIR", File.expand_path("../docs/screenshots", __dir__))
PASSWORD = ENV.fetch("DEMO_PASSWORD") { File.read(File.expand_path("../db/seeds/demo_workspace.rb", __dir__))[/DEVELOPMENT_PASSWORD = "([^"]+)"/, 1] }
DESKTOP = [ 1440, 900 ].freeze
PHONE = [ 390, 844 ].freeze

class Camera
  # Desktop pages keep this much room for a scrollbar. The window is made wider
  # by the same amount and the empty strip is left out of the picture.
  SCROLLBAR = 15

  def initialize(size: DESKTOP, scheme: "light", account: "meilin")
    @area = { x: 0, y: 0, width: size[0], height: size[1] }
    width = size[0] + (size == DESKTOP ? SCROLLBAR : 0)
    options = { "no-sandbox" => nil, "force-color-profile" => "srgb" }
    options["host-resolver-rules"] = ENV["SCREENSHOT_RESOLVER"] if ENV["SCREENSHOT_RESOLVER"]
    @browser = Ferrum::Browser.new(browser_path: ENV["BROWSER_PATH"], browser_options: options, window_size: size, timeout: 30)
    @browser.page.command("Emulation.setDeviceMetricsOverride", width: width, height: size[1], deviceScaleFactor: 1, mobile: size == PHONE)
    @browser.page.command("Emulation.setScrollbarsHidden", hidden: true)
    @browser.page.command("Emulation.setEmulatedMedia", features: [ { name: "prefers-color-scheme", value: scheme }, { name: "prefers-reduced-motion", value: "reduce" } ])
    sign_in(account)
  end

  def shoot(name, path)
    visit(path)
    yield @browser if block_given?
    settle
    FileUtils.mkdir_p(OUTPUT)
    @browser.screenshot(path: File.join(OUTPUT, "#{name}.png"), area: @area)
    overflow = @browser.evaluate("document.documentElement.scrollWidth - document.documentElement.clientWidth")
    puts "#{name}.png  #{location.delete_prefix(BASE_URL)}#{"  (page is #{overflow}px too wide)" if overflow.positive?}"
  end

  def close = @browser.quit

  private

  def sign_in(account)
    visit("/sign-in")
    @browser.at_css("#user_email").focus.type("#{account}@meranti.example")
    @browser.at_css("#user_password").focus.type(PASSWORD, :Enter)
    100.times { location.end_with?("/sign-in") ? sleep(0.1) : break }
    raise "Could not sign in as #{account}. Is the demo workspace loaded?" if location.end_with?("/sign-in")
  end

  def location = @browser.evaluate("window.location.href")

  def visit(path)
    @browser.go_to("#{BASE_URL}#{path}")
    settle
  end

  def settle
    @browser.network.wait_idle(timeout: 10)
    50.times { @browser.evaluate("document.fonts.status === 'loaded' && document.readyState === 'complete'") ? break : sleep(0.1) }
    sleep 0.2
  end
end

# Demo ids differ between seeds, so plans and requests are opened from a list.
def follow(browser, link)
  target = browser.css("main a").find { |anchor| anchor.text.include?(link) } || raise("No link \"#{link}\" on this page")
  browser.go_to(URI.join(BASE_URL, target.attribute("href")).to_s)
end

if $PROGRAM_NAME == __FILE__
  production = "/w/meranti-labs/p/storefront/production"
  desktop = Camera.new
  desktop.shoot("01-dashboard", production)
  desktop.shoot("02-flags", "#{production}/flags")
  desktop.shoot("04-rollout", "#{production}/releases?view=open") { |browser| follow(browser, "new-checkout") }
  desktop.shoot("05-approval", "#{production}/releases") { |browser| follow(browser, "search-ranking") }
  desktop.shoot("06-analytics", "#{production}/analytics")
  desktop.shoot("10-automatic-brake", "#{production}/releases?view=review") { |browser| follow(browser, "address-autofill") }
  desktop.close

  developer = Camera.new(account: "priya")
  developer.shoot("03-targeting", "/w/meranti-labs/p/storefront/staging/flags/search-ranking/targeting") do |browser|
    browser.at_css("#preview_context").focus.type([ :Control, "a" ], '{ "targeting_key": "customer-42", "plan": "beta" }')
    browser.css("button").find { |button| button.text.strip == "Test" }.click
    50.times { browser.at_css("#preview_result code") ? break : sleep(0.1) }
    browser.execute("document.activeElement.blur()")
  end
  developer.shoot("11-copy-to-production", "#{production}/flags/express-shipping/copy?from=staging") do |browser|
    browser.at_css("#copy_reason").focus.type("The couriers now deliver everywhere. Tested in staging for a month.")
    browser.execute("document.activeElement.blur()")
  end
  developer.close

  owner = Camera.new(account: "aisyah")
  owner.shoot("07-audit", production) { |browser| browser.go_to("#{BASE_URL}/w/meranti-labs/audit-log") }
  owner.close

  dark = Camera.new(scheme: "dark")
  dark.shoot("08-dark-mode", "#{production}/flags/checkout-button")
  dark.close

  phone = Camera.new(size: PHONE)
  phone.shoot("09-mobile", "#{production}/flags/new-checkout")
  phone.close
end
