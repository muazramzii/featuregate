require "active_support/testing/time_helpers"

# Builds the demo workspace through the application's own services, so every
# record is one that a person could have produced. The clock is moved back to
# give the history some depth. Evaluation counts are generated from a fixed
# random seed, results from fixed failure rates, and the dashboard labels both as
# simulated.
class DemoWorkspace
  include ActiveSupport::Testing::TimeHelpers

  SLUG = "meranti-labs"
  DEVELOPMENT_PASSWORD = "meranti-demo-only"
  PEOPLE = {
    "owner" => [ "Aisyah Rahman", "aisyah" ], "admin" => [ "Daniel Tan", "daniel" ], "developer" => [ "Priya Nair", "priya" ],
    "qa" => [ "Hafiz Osman", "hafiz" ], "release_manager" => [ "Mei Lin Wong", "meilin" ], "viewer" => [ "Tom Becker", "tom" ]
  }.freeze

  def call
    return puts("The Meranti Labs demo workspace already exists.") if Organization.exists?(slug: SLUG)

    @now = Time.current.change(usec: 0)
    ActiveRecord::Base.transaction do
      at(45.days) { create_people_and_projects }
      at(44.days) { create_segments }
      build_storefront
      build_mobile_api
      create_api_keys
      record_traffic
      # Nobody has to hear about a rollout that stopped before this workspace existed.
      OutboxEvent.where(event_type: "rollout_plan.stopped").update_all(processed_at: @now)
    end
    Outbox.drain(limit: 500)
    puts "Demo workspace ready. Sign in as #{email('aisyah')} or any other demo account; the README lists them."
  ensure
    travel_back
  end

  private

  def at(ago, &) = travel_to(@now - ago, &)

  def email(name) = "#{name}@meranti.example"

  def password
    return ENV.fetch("DEMO_PASSWORD") if Rails.env.production?

    ENV.fetch("DEMO_PASSWORD", DEVELOPMENT_PASSWORD)
  end

  def create_people_and_projects
    users = PEOPLE.transform_values { |name, account| User.create!(name: name, email: email(account), password: password) }
    @organization = Workspaces::Create.call(user: users["owner"], name: "Meranti Labs", project_name: "Storefront")
    @organization.update!(settings: @organization.settings.merge("demo" => true))
    @members = users.to_h do |role, user|
      [ role, @organization.memberships.find_or_create_by!(user: user) { |membership| membership.role = role } ]
    end
    @storefront = @organization.projects.first
    Workspaces::Projects.new(@storefront, member(:admin)).update!(description: "Web shop: catalogue, cart and checkout")
    @mobile = Workspaces::Create.create_project(membership: member(:admin),
      attributes: { name: "Mobile API", key: "mobile-api", description: "Backend for the iOS and Android apps" })
  end

  def member(role) = @members.fetch(role.to_s)

  def create_segments
    segments = Workspaces::Segments.new(member(:developer))
    @staff = segments.create!(project: @storefront, attributes: { key: "internal-staff", name: "Internal staff", description: "Everyone who works at Meranti Labs" },
      conditions: [ attribute("staff", "equals", true) ])
    @beta = segments.create!(project: @storefront, attributes: { key: "beta-testers", name: "Beta testers", description: "Customers who asked to try things early" },
      conditions: [ attribute("plan", "equals", "beta") ])
    segments.create!(project: @storefront, attributes: { key: "southeast-asia", name: "Southeast Asia", description: "" },
      conditions: [ attribute("country", "in", %w[MY SG ID TH]) ])
  end

  def build_storefront
    checkout = at(40.days) { flag("new-checkout", "New checkout", tags: %w[checkout], description: "One-page checkout. Remove the flag two weeks after everyone has it.") }
    at(39.days) { edit(checkout, :development, :developer, "Building it") { |snapshot| on(snapshot) } }
    at(20.days) { edit(checkout, :staging, :qa, "Ready for the test plan") { |snapshot| on(snapshot) } }
    at(12.days) do
      release(checkout, "Internal staff first. Nobody else sees a difference.") do |snapshot|
        snapshot.merge("enabled" => true, "rules" => [ rule("Internal staff", in_segment(@staff), "on") ])
      end
    end
    at(5.days) do
      plan = roll_out(checkout, "on", [ [ 10, nil ], [ 50, @now + 2.days ], [ 100, nil ] ], "Payments has tested it with real cards. Support knows what to look for.", brake: "hold")
      Releases::RolloutWorkflow.new(plan, member(:release_manager)).approve!
      travel 3.hours
      Releases::RolloutWorkflow.new(plan.reload, member(:release_manager)).advance!(step_id: plan.next_step.id)
    end
    report_results(config(checkout, :production), from: @now - 5.days + 3.hours, to: @now, per_hour: 400, share: 0.1, failures: { "on" => 0.011, "off" => 0.012 })

    button = at(33.days) do
      flag("checkout-button", "Checkout button", type: "string", tags: %w[checkout experiment], description: "Which button people see on the cart page.",
        variations: [ [ "one-tap", "One tap", "one-tap" ], [ "green", "Green", "green" ], [ "control", "Current button", "control" ] ])
    end
    split = { "one-tap" => 2_500, "green" => 2_500, "control" => 5_000 }
    at(32.days) { edit(button, :staging, :developer, "Try all three") { |snapshot| snapshot.merge("enabled" => true, "default_weights" => split) } }
    at(26.days) { release(button, "Start the button test with half of the traffic.") { |snapshot| snapshot.merge("enabled" => true, "default_weights" => split) } }

    shipping = at(38.days) { flag("express-shipping", "Express shipping", tags: %w[delivery], owner: :admin, description: "Next-day delivery where the courier offers it.") }
    at(37.days) { edit(shipping, :staging, :developer, "Courier sandbox is connected") { |snapshot| on(snapshot) } }
    at(30.days) do
      release(shipping, "Open express delivery in the two countries with a contract.") do |snapshot|
        snapshot.merge("enabled" => true, "rules" => [ rule("Malaysia and Singapore", attribute("country", "in", %w[MY SG]), "on") ])
      end
    end

    banner = at(16.days) { flag("holiday-banner", "Holiday banner", tags: %w[marketing], owner: :admin, description: "Seasonal banner above the header.") }
    at(15.days) { release(banner, "The campaign starts today.") { |snapshot| on(snapshot) } }
    at(26.hours) { Flags::KillSwitch.call(config: config(banner, :production), membership: member(:release_manager), reason: "The banner covers the cart button on small phones.") }

    ranking = at(18.days) do
      flag("search-ranking", "Search ranking", type: "json", tags: %w[search], description: "Parameters for product search.",
        variations: [ [ "semantic", "Semantic", { "algorithm" => "semantic", "boost" => 1.4 } ], [ "baseline", "Baseline", { "algorithm" => "keyword", "boost" => 1.0 } ] ])
    end
    at(9.days) do
      edit(ranking, :staging, :developer, "Compare the results with the baseline") do |snapshot|
        snapshot.merge("enabled" => true, "rules" => [ rule("Test accounts", attribute("targeting_key", "in", %w[test-search-1 test-search-2]), "semantic"), rule("Beta testers", in_segment(@beta), "semantic") ])
      end
    end
    # Everything that was tried in staging, except the rule for the test accounts.
    at(5.hours) { copy_to_production(ranking, %w[state rule:beta-testers], "Beta testers asked for better search. Everyone else stays on the baseline.") }

    saved = at(14.days) { flag("saved-carts", "Saved carts", tags: %w[checkout], description: "Keep a cart for signed-in customers across devices.") }
    at(13.days) { edit(saved, :staging, :qa, "Start testing") { |snapshot| on(snapshot) } }
    at(6.days) { release(saved, "Turn it on for staff.") { |snapshot| snapshot.merge("enabled" => true, "rules" => [ rule("Internal staff", in_segment(@staff), "on") ]) } }
    at(3.hours) { roll_out(saved, "on", [ [ 5, nil ], [ 25, nil ], [ 100, nil ] ], "Staff have used it for a week without a lost cart.") }

    threshold = at(35.days) do
      flag("free-shipping-from", "Free shipping from", type: "number", lifecycle: "permanent", tags: %w[delivery], owner: :admin, description: "Order value in MYR above which delivery is free.",
        variations: [ [ "low", "80", 80 ], [ "high", "150", 150 ], [ "standard", "100", 100 ] ])
    end
    at(28.days) { release(threshold, "Match the published delivery terms.") { |snapshot| snapshot.merge("enabled" => true) } }

    at(43.days) { flag("maintenance-mode", "Maintenance mode", lifecycle: "permanent", tags: %w[operations], owner: :release_manager, description: "Shows the maintenance page and stops new orders.") }
    coupons = at(43.days) { flag("legacy-coupons", "Legacy coupons", lifecycle: "deprecated", owner: :admin, description: "Old coupon engine. The code that asks for it is almost gone.") }
    at(42.days) { release(coupons, "Keep the old engine for open coupons.") { |snapshot| on(snapshot) } }
    at(41.days) { flag("gift-notes", "Gift notes", description: "Let people add a note to an order.") }
    panel = at(4.days) { flag("recommendations", "Recommendations", tags: %w[search experiment], description: "Related products under the cart.") }
    at(3.days) { edit(panel, :development, :developer, "First version") { |snapshot| on(snapshot) } }

    at(2.days) do
      edit(panel, :staging, :developer, "Ready to try with test customers") { |snapshot| snapshot.merge("enabled" => true) }
      plan = roll_out(panel, "on", [ [ 50, nil ], [ 100, nil ] ], "See how the automatic brake behaves. examples/checkout/brake.rb breaks this on purpose.",
        environment: :staging, brake: "revert", min_outcomes: 50)
      Releases::RolloutWorkflow.new(plan.reload, member(:qa)).advance!(step_id: plan.next_step.id)
    end

    autofill = at(17.days) { flag("address-autofill", "Address autofill", tags: %w[checkout delivery], description: "Suggests addresses while the customer types.") }
    at(16.days) { edit(autofill, :staging, :qa, "Works with the test addresses") { |snapshot| on(snapshot) } }
    at(8.days) { release(autofill, "Switch it on for nobody yet, so that a rollout can start.") { |snapshot| snapshot.merge("enabled" => true) } }
    plan = at(7.hours) do
      plan = roll_out(autofill, "on", [ [ 10, nil ], [ 50, @now + 1.day ], [ 100, @now + 3.days ] ], "Fewer typing mistakes in addresses.", brake: "hold")
      Releases::RolloutWorkflow.new(plan, member(:release_manager)).approve!
      travel 30.minutes
      Releases::RolloutWorkflow.new(plan.reload, member(:release_manager)).advance!(step_id: plan.next_step.id)
    end
    # The address service fails for a while, and only the new code depends on it.
    report_results(plan.flag_config, from: @now - 6.5.hours, to: @now - 2.hours, per_hour: 300, share: 0.1, failures: { "on" => 0.01, "off" => 0.012 })
    report_results(plan.flag_config, from: @now - 2.hours, to: @now - 90.minutes, per_hour: 2_400, share: 0.1, failures: { "on" => 0.18, "off" => 0.012 })
    at(91.minutes) { Releases::RolloutWorkflow.new(plan.reload).check_brake! }

    finished = at(43.days) { flag("new-product-page", "New product page", description: "Everyone has it. The old page is gone.") }
    at(10.days) { Flags::Lifecycle.new(finished, member(:developer)).archive!(confirmation: finished.key) }

    at(4.days) do
      request = propose(button, "Everyone to one tap.") { |snapshot| snapshot.merge("default_weights" => { "one-tap" => 10_000, "green" => 0, "control" => 0 }) }
      travel 2.hours
      Releases::ChangeRequestWorkflow.new(request, member(:release_manager)).reject!(note: "The test needs another week before we can say anything.")
    end

    # Flags keep the version they were reviewed with until someone updates them.
    at(2.days) do
      Workspaces::Segments.new(member(:developer)).revise!(@beta.reload, attributes: {}, base_version: 1,
        conditions: [ attribute("plan", "equals", "beta"), attribute("app_version", "gte", 5) ])
    end
  end

  def build_mobile_api
    digest = at(25.days) { flag("push-digest", "Push digest", project: @mobile, tags: %w[notifications], description: "Group notifications into one message a day.") }
    at(24.days) { edit(digest, :staging, :developer, "Try it with test devices") { |snapshot| on(snapshot) } }
    limit = at(22.days) do
      flag("sync-batch-size", "Sync batch size", project: @mobile, type: "number", lifecycle: "permanent", description: "Rows the app asks for in one sync.",
        variations: [ [ "large", "500", 500 ], [ "small", "100", 100 ] ])
    end
    at(21.days) { release(limit, "Use small batches everywhere for now.") { |snapshot| snapshot.merge("enabled" => true) } }
  end

  def flag(key, name, project: @storefront, type: "boolean", variations: [], owner: :developer, **attributes)
    Flags::Create.call(project: project, membership: member(:developer), variations: variations.map { |item| %i[key name value].zip(item).to_h },
      attributes: { key: key, name: name, value_type: type, owner_id: member(owner).user_id, **attributes })
  end

  def config(flag, environment) = flag.config_for(flag.project.environments.find_by!(kind: environment.to_s))

  def on(snapshot) = snapshot.merge("enabled" => true, "default_variation" => "on")

  def edit(flag, environment, role, reason, &)
    target = config(flag, environment)
    Flags::ConfigWriter.new(target).commit(expected_version_id: target.current_version_id, kind: "edit", actor: member(role).user, reason: reason, &)
  end

  def propose(flag, reason, &)
    target = config(flag, :production)
    Releases::ChangeRequestWorkflow.propose!(config: target, membership: member(:developer), base_version_id: target.current_version_id, reason: reason, &)
  end

  def copy_to_production(flag, picks, reason)
    copy = Flags::EnvironmentCopy.new(source: config(flag, :staging), target: config(flag, :production))
    copy.call(membership: member(:developer), picks: picks, reason: reason, source_version_id: copy.source.current_version_id, base_version_id: copy.target.current_version_id)
  end

  # Proposed by a developer, then approved and applied by the release manager.
  def release(flag, reason, &)
    workflow = Releases::ChangeRequestWorkflow.new(propose(flag, reason, &), member(:release_manager))
    travel 40.minutes
    workflow.approve!
    travel 5.minutes
    workflow.apply!
  end

  def roll_out(flag, variation, steps, reason, environment: :production, brake: nil, min_outcomes: 100)
    target = config(flag, environment)
    settings = Releases::Brake::Settings.new(action: brake, max_increase: 200, min_outcomes: min_outcomes) if brake
    Releases::RolloutWorkflow.create!(config: target, membership: member(:developer), base_version_id: target.current_version_id, variation: variation, reason: reason, brake: settings,
      steps: steps.map { |percent, time| Releases::RolloutWorkflow::StepInput.new(basis_points: percent * 100, scheduled_at: time) })
  end

  def attribute(name, operator, value) = { "type" => "attribute", "attribute" => name, "operator" => operator, "value" => value }

  def in_segment(segment)
    version = segment.segment_versions.order(:version_number).last
    { "type" => "segment", "operator" => "in_segment", "segment_key" => segment.key, "segment_version" => version.version_number, "segment_version_id" => version.id }
  end

  def rule(name, conditions, variation)
    { "id" => name.parameterize, "name" => name, "conditions" => Array.wrap(conditions), "serve" => { "variation" => variation } }
  end

  # The tokens are thrown away. bin/rails demo:key issues one you can use.
  def create_api_keys
    keys = Workspaces::ApiKeys.new(member(:admin))
    environments = @storefront.environments.index_by(&:kind)
    web = at(36.days) { keys.issue!(environment: environments["production"], name: "Storefront web", scopes: %w[evaluate events]).first }
    worker = at(36.days) { keys.issue!(environment: environments["production"], name: "Order worker", scopes: %w[evaluate], expires_at: @now + 60.days).first }
    old = at(36.days) { keys.issue!(environment: environments["production"], name: "Load test", scopes: %w[evaluate]).first }
    at(29.days) { keys.revoke!(old) }
    staging = at(36.days) { keys.issue!(environment: environments["staging"], name: "Storefront staging", scopes: %w[evaluate events]).first }
    { web => 1.minute, worker => 14.minutes, old => 30.days, staging => 2.hours }.each { |key, ago| key.update_columns(last_used_at: @now - ago) }
  end

  # Hourly counts for 30 days. What each hour serves follows the version that
  # was current then, so the charts line up with the history.
  def record_traffic
    random = Random.new(20_261)
    volume = { "production" => 420, "staging" => 9 }
    popularity = { "new-checkout" => 1.0, "checkout-button" => 1.3, "express-shipping" => 0.7, "free-shipping-from" => 1.1, "holiday-banner" => 1.6, "search-ranking" => 0.9, "address-autofill" => 0.7,
      "saved-carts" => 0.6, "maintenance-mode" => 1.8, "legacy-coupons" => 0.15, "sync-batch-size" => 1.2, "push-digest" => 0.4 }
    hours = (0...(30 * 24)).map { |ago| (@now - ago.hours).utc.beginning_of_hour }
    configs = FlagConfig.joins(:environment, :feature_flag).includes(:environment, :flag_versions, :feature_flag)
      .where(project_id: @organization.projects.select(:id), environments: { kind: volume.keys }, feature_flags: { key: popularity.keys })

    configs.find_each do |config|
      versions = config.flag_versions.sort_by(&:version_number).reverse
      rows = hours.flat_map do |hour|
        version = versions.find { |item| item.created_at <= hour } or next []
        requests = volume.fetch(config.environment.kind) * popularity.fetch(config.feature_flag.key) * daily_rhythm(hour) * random.rand(0.85..1.15)
        split(version.snapshot, requests).filter_map { |variant, reason, count| traffic_row(config, hour, variant, reason, count, random) }
      end
      rows.each_slice(500) { |slice| EvaluationBucket.increment!(slice) }
    end
  end

  # What an app would have reported, in blocks of ten minutes. Failures are spread
  # evenly, so the brake sees the rates given here and no lucky or unlucky streaks.
  def report_results(config, from:, to:, per_hour:, share:, failures:)
    slots = ((to - from) / 10.minutes).floor
    rows = failures.flat_map do |variation, rate|
      results = per_hour / 6.0 * (variation == "on" ? share : 1 - share)
      totals = [ 1, rate ].map { |factor| Array.new(slots + 1) { |index| (index * results * factor).floor }.each_cons(2).map { |a, b| b - a } }
      totals.transpose.each_with_index.map do |(count, errors), index|
        { flag_config_id: config.id, bucket_start: (from + (index * 10.minutes)).utc.beginning_of_minute, variant_key: variation, ok_count: count - errors, error_count: errors }
      end
    end
    rows.each_slice(500) { |slice| OutcomeBucket.increment!(slice) }
  end

  # Quiet at night and busy in the evening, Malaysian time.
  def daily_rhythm(hour)
    local = (hour.hour + 8) % 24
    0.25 + (0.75 * Math.sin(Math::PI * ((local - 4) % 24) / 24.0)**2) * (hour.wday.in?([ 0, 6 ]) ? 1.25 : 1.0)
  end

  def split(snapshot, requests)
    return [ [ snapshot["off_variation"], "OFF", requests ] ] unless snapshot["enabled"]

    matched = snapshot["rules"].any? ? requests * (snapshot["rules"].first["name"] == "Malaysia and Singapore" ? 0.6 : 0.04) : 0
    rest = requests - matched
    groups = snapshot["rules"].first(1).map do |item|
      [ item["serve"]["variation"], item["conditions"].any? { |condition| condition["type"] == "segment" } ? "SEGMENT_MATCH" : "TARGET_MATCH", matched ]
    end
    return groups << [ snapshot["default_variation"], "DEFAULT", rest ] if snapshot["default_weights"].nil?

    groups + snapshot["default_weights"].map { |key, points| [ key, "ROLLOUT", rest * points / 10_000.0 ] }
  end

  def traffic_row(config, hour, variant, reason, amount, random)
    count = amount.round
    return if count.zero?

    { flag_config_id: config.id, bucket_start: hour, variant_key: variant, reason: reason, count: count, error_count: 0, latency_sum_ms: (count * random.rand(2.4..4.2)).round(2) }
  end
end
