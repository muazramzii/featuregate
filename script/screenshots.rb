# Takes the README screenshots from a running copy of the demo workspace.
#
#   docker compose exec web bundle exec ruby script/screenshots.rb
#   docker compose exec web bundle exec ruby script/screenshots.rb visitor    # only one of the SESSIONS below
#
# The two pictures of the sample shop need it running as well. Pass its address,
# as seen from where this script runs, in SHOP_URL.
#
# Nothing is drawn or edited: each file is what a headless Chromium shows for a
# signed-in demo account.
require "ferrum"
require "fileutils"

BASE_URL = ENV.fetch("SCREENSHOT_URL", "http://localhost:3000")
OUTPUT = ENV.fetch("SCREENSHOT_DIR", File.expand_path("../docs/screenshots", __dir__))
PASSWORD = ENV.fetch("DEMO_PASSWORD") { File.read(File.expand_path("../app/models/demo.rb", __dir__))[/DEVELOPMENT_PASSWORD = "([^"]+)"/, 1] }
DESKTOP = [ 1440, 900 ].freeze
PHONE = [ 390, 844 ].freeze
SHOP = [ 640, 300 ].freeze
FORM = [ 480, 800 ].freeze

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
    sign_in(account) if account
  end

  def shoot(name, path, whole_page: false)
    visit(path)
    yield @browser if block_given?
    settle
    FileUtils.mkdir_p(OUTPUT)
    @browser.screenshot(path: File.join(OUTPUT, "#{name}.png"), **(whole_page ? { full: true } : { area: @area }))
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
    @browser.go_to(URI.join(BASE_URL, path).to_s)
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

STOREFRONT = "/w/meranti-labs/p/storefront".freeze
PRODUCTION = "#{STOREFRONT}/production".freeze
WORKSPACE = "/w/meranti-labs".freeze

def press(browser, label)
  browser.css("main button").find { |button| button.text.strip == label }&.click || raise("No button \"#{label}\" on this page")
end

# One browser per person. They work at the same time, each on their own pages.
SESSIONS = {
  visitor: lambda do
    camera = Camera.new(account: nil, size: FORM)
    camera.shoot("12-sign-in", "/sign-in", whole_page: true)
    camera.shoot("13-sign-up", "/sign-up")
    camera
  end,
  release_manager: lambda do
    camera = Camera.new(account: "meilin")
    camera.shoot("01-dashboard", PRODUCTION)
    camera.shoot("02-flags", "#{PRODUCTION}/flags")
    camera.shoot("23-releases", "#{PRODUCTION}/releases?view=all")
    camera.shoot("04-rollout", "#{PRODUCTION}/releases?view=open") { |browser| follow(browser, "new-checkout") }
    camera.shoot("05-approval", "#{PRODUCTION}/releases") { |browser| follow(browser, "search-ranking") }
    camera.shoot("10-automatic-brake", "#{PRODUCTION}/releases?view=review") { |browser| follow(browser, "address-autofill") }
    camera.shoot("06-analytics", "#{PRODUCTION}/analytics")
    camera.shoot("20-kill-switch", "#{PRODUCTION}/flags/checkout-button") { |browser| press(browser, "Kill switch") }
    camera
  end,
  developer: lambda do
    camera = Camera.new(account: "priya")
    camera.shoot("03-targeting", "#{STOREFRONT}/staging/flags/search-ranking/targeting") do |browser|
      browser.at_css("#preview_context").focus.type([ :Control, "a" ], '{ "targeting_key": "customer-42", "plan": "beta" }')
      press(browser, "Test")
      50.times { browser.at_css("#preview_result code") ? break : sleep(0.1) }
      browser.execute("document.activeElement.blur()")
    end
    camera.shoot("11-copy-to-production", "#{PRODUCTION}/flags/express-shipping/copy?from=staging") do |browser|
      browser.at_css("#copy_reason").focus.type("The couriers now deliver everywhere. Tested in staging for a month.")
      browser.execute("document.activeElement.blur()")
    end
    camera.shoot("15-new-flag", "#{PRODUCTION}/flags/new")
    camera.shoot("16-flag", "#{PRODUCTION}/flags/new-checkout")
    camera.shoot("17-variations", "#{PRODUCTION}/flags/checkout-button/variations")
    camera.shoot("18-history", "#{PRODUCTION}/flags/new-checkout/history")
    camera.shoot("19-flag-analytics", "#{PRODUCTION}/flags/new-checkout/analytics?range=7d")
    camera.shoot("21-segments", "#{PRODUCTION}/segments")
    camera.shoot("22-segment", "#{PRODUCTION}/segments/beta-testers")
    camera.shoot("24-plan-rollout", "#{PRODUCTION}/rollouts/new?flag=express-shipping")
    camera
  end,
  owner: lambda do
    camera = Camera.new(account: "aisyah")
    camera.shoot("07-audit", PRODUCTION) { |browser| browser.go_to("#{BASE_URL}#{WORKSPACE}/audit-log") }
    camera.shoot("14-projects", "#{WORKSPACE}/projects")
    camera.shoot("25-api-keys", "#{PRODUCTION}/api-keys")
    camera.shoot("26-members", "#{WORKSPACE}/members")
    camera.shoot("27-settings", "#{WORKSPACE}/settings")
    camera.shoot("28-documentation", "#{WORKSPACE}/docs/concepts")
    camera
  end,
  profile: lambda do
    camera = Camera.new(account: "tom", size: FORM)
    camera.shoot("29-profile", "/profile")
    camera
  end,
  dark: lambda do
    camera = Camera.new(account: "daniel", scheme: "dark")
    camera.shoot("08-dark-mode", "#{PRODUCTION}/flags/checkout-button")
    camera
  end,
  phone: lambda do
    camera = Camera.new(account: "hafiz", size: PHONE)
    camera.shoot("09-mobile", "#{PRODUCTION}/flags/new-checkout")
    camera
  end,
  shopper: lambda do
    camera = Camera.new(account: nil, size: SHOP)
    # Which customer gets which button differs between seeds, so look for them.
    { "30-shop-current-button" => "control", "31-shop-green-button" => "green" }.each do |name, button|
      camera.shoot(name, "#{ENV.fetch("SHOP_URL")}/?customer=1") do |browser|
        50.times { browser.at_css("body").text.include?(%(The button is "#{button}")) ? break : browser.go_to(URI.join(ENV.fetch("SHOP_URL"), browser.at_css("a").attribute("href")).to_s) }
      end
    end
    camera
  end
}.freeze

if $PROGRAM_NAME == __FILE__
  Thread.abort_on_exception = true
  sessions = ENV["SHOP_URL"] ? SESSIONS : SESSIONS.except(:shopper)
  sessions = ARGV.any? ? sessions.fetch_values(*ARGV.map(&:to_sym)) : sessions.values
  sessions.each_slice(4) { |some| some.map { |session| Thread.new { session.call.close } }.each(&:join) }
end
