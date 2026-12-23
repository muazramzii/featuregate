require "capybara/rspec"
require "capybara/cuprite"

# Keeps what the browser refused to load because of the content security policy.
# Such a refusal leaves the page half working without failing a test by itself.
class PolicyViolations
  attr_reader :messages

  def initialize = @messages = []

  def puts(message)
    @messages << message if message.include?("violates the following Content Security Policy")
  end
end

BROWSER_LOG = PolicyViolations.new

Capybara.register_driver(:chromium) do |app|
  Capybara::Cuprite::Driver.new(app, browser_path: ENV["BROWSER_PATH"], browser_options: { "no-sandbox" => nil, "disable-dev-shm-usage" => nil },
    window_size: [ 1440, 900 ], js_errors: true, timeout: 20, process_timeout: 40, logger: BROWSER_LOG)
end
Capybara.server = :puma, { Silent: true, Threads: "1:4" }
Capybara.default_max_wait_time = 8
Capybara.disable_animation = true
Capybara.enable_aria_label = true

module BrowserHelpers
  # Another person in a browser of their own.
  def as(user)
    Capybara.using_session(user.email) do
      visit "/sign-in"
      if page.has_field?("Email", wait: 2)
        fill_in "Email", with: user.email
        fill_in "Password", with: attributes_for(:user)[:password]
        click_button "Sign in"
        expect(page).to have_no_field("Password")
      end
      yield
    end
  end

  def in_dialog(button, &)
    expect(page).to have_no_css("dialog[open]")
    click_button button, exact: true
    within("dialog[open]", &)
  end

  def evaluate(token, flag_key, context: {}, default: false)
    uri = URI("#{page.server_url}/api/v1/evaluate")
    body = { flag_key: flag_key, context: context, default: default }.to_json
    JSON.parse(Net::HTTP.post(uri, body, "Content-Type" => "application/json", "Authorization" => "Bearer #{token}").body)
  end

  def environment_path_for(workspace, key) = "/w/#{workspace.organization.slug}/p/#{workspace.project.key}/#{key}"
end

RSpec.configure do |config|
  config.include BrowserHelpers, type: :system
  config.before(:each, type: :system) { driven_by :chromium }
  config.after(:each, type: :system) do
    messages = BROWSER_LOG.messages.dup
    BROWSER_LOG.messages.clear
    expect(messages).to eq([])
  end
end
