require "rails_helper"
require "json_schemer"

# Every answer below is checked against docs/api/openapi.yaml, so the
# description can't drift away from the API.
RSpec.describe "OpenAPI description" do
  path = Rails.root.join("docs/api/openapi.yaml")
  document = YAML.safe_load(path.read)
  schemer = JSONSchemer.openapi(document)
  let(:workspace) { TestWorkspace.new }
  let(:token) { workspace.api_key.last }

  def follow(document, node)
    node = document.dig(*node["$ref"].delete_prefix("#/").split("/")) while node.key?("$ref")
    node
  end

  define_method(:expect_documented) do |status, verb = request.request_method.downcase, route = request.path|
    expect(response.status).to eq(status)
    described = follow(document, document.dig("paths", route, verb, "responses", status.to_s) || raise("#{status} is not documented for #{route}"))
    schema = described.dig("content", "application/json", "schema")
    problems = schemer.ref(schema.fetch("$ref")).validate(json).map { |problem| problem["error"] }
    expect(problems).to be_empty
    described.fetch("headers", {}).each_key { |name| expect(response.headers[name]).to be_present }
  end

  it "is valid OpenAPI and lists every API route" do
    expect(schemer.validate.to_a).to be_empty
    routes = Rails.application.routes.routes.filter_map do |route|
      path = route.path.spec.to_s.delete_suffix("(.:format)")
      [ path, route.verb.downcase ] if path.start_with?("/api/", "/health/")
    end
    expect(document["paths"].flat_map { |route, verbs| verbs.keys.map { |verb| [ route, verb ] } }).to match_array(routes)
  end

  it "has examples that match its own schemas" do
    document["paths"].each_value do |verbs|
      verbs.each_value do |operation|
        [ operation["requestBody"], *operation["responses"].values.map { |answer| follow(document, answer) } ].compact.each do |node|
          content = node.dig("content", "application/json")
          expect(schemer.ref(content.dig("schema", "$ref")).valid?(content["example"])).to be(true), content["example"].inspect if content["example"]
        end
      end
    end
  end

  it "describes evaluations of every kind of flag" do
    values = { "boolean" => [ [ "on", true ], [ "off", false ] ], "string" => [ %w[a x], %w[b y] ], "number" => [ [ "a", 1.5 ], [ "b", 2 ] ], "json" => [ [ "a", { "x" => 1 } ], [ "b", [ 1 ] ] ] }
    keys = values.map do |type, variations|
      flag = workspace.flag(key: "#{type}-flag", value_type: type, variations: variations.map { |key, value| { key: key, name: key, value: value } })
      workspace.configure(workspace.config(flag, :production), enabled: true)
      flag.key
    end
    [ *keys, "unknown" ].each do |key|
      api_post "evaluate", { flag_key: key, context: { targeting_key: "a" }, default: nil }, token: token
      expect_documented 200
    end
    api_post "evaluate/batch", { flags: [ *keys, "unknown" ].map { |key| { flag_key: key, default: 1 } } }, token: token
    expect_documented 200
  end

  it "describes reported results" do
    outcomes = [ { flag_key: workspace.flag.key, variation_key: "on", ok: 3, errors: 1 }, { flag_key: "ghost" } ]
    2.times do
      api_post "outcomes", { report_id: "report-0001", outcomes: outcomes }, token: token
      expect_documented 202
    end
  end

  it "describes events and health" do
    flag = workspace.flag
    api_post "events", { events: [ { event_id: "event-0001", flag_key: flag.key, variation_key: "on", reason: "DEFAULT" }, { event_id: "x" } ] }, token: token
    expect_documented 202
    get "/health/live"
    expect_documented 200
    get "/health/ready"
    expect_documented 200
    allow_any_instance_of(ActiveRecord::MigrationContext).to receive(:needs_migration?).and_return(true)
    get "/health/ready"
    expect_documented 503
  end

  it "describes every error" do
    other_scope = { "evaluate" => "events", "evaluate/batch" => "events", "events" => "evaluate", "outcomes" => "evaluate" }
    other_scope.each do |path, scope|
      api_post path, raw: "{", token: token
      expect_documented 400
      api_post path, {}
      expect_documented 401
      api_post path, {}, token: workspace.api_key("production", scopes: [ scope ]).last
      expect_documented 403
      api_post path, { padding: "x" * 256.kilobytes }, token: token
      expect_documented 413
      api_post path, {}, token: token
      expect_documented 422
      with_rate_limits do
        61.times { api_post path, {} }
        expect_documented 429
      end
    end
    api_post "evaluate", { flag_key: "a", context: { nested: {} } }, token: token
    expect_documented 422
    expect(json["reason"]).to eq("INVALID_CONTEXT")
  end
end
