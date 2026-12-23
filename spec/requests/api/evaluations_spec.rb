require "rails_helper"

RSpec.describe "Evaluation API" do
  let(:workspace) { TestWorkspace.new }
  let(:flag) { workspace.flag }
  let(:config) { workspace.config(flag, :production) }
  let(:key) { workspace.api_key.first }
  let(:token) { workspace.api_key.last }

  def evaluate(context: { targeting_key: "user-1" }, default: false, flag_key: flag.key, with: token)
    api_post "evaluate", { flag_key: flag_key, context: context, default: default }, token: with
  end

  describe "authentication" do
    before { flag }

    it "refuses requests without a usable key and says nothing about why" do
      revoked, revoked_token = workspace.api_key
      Workspaces::ApiKeys.new(workspace.member(:owner)).revoke!(revoked)
      _, expired_token = workspace.api_key("production", expires_at: 1.hour.from_now)
      wrong_secret = token[0...-6] + (token.end_with?("AAAAAA") ? "BBBBBB" : "AAAAAA")
      travel 2.hours

      bodies = [ nil, "", "nonsense", wrong_secret, revoked_token, expired_token ].map do |credential|
        evaluate(with: credential)
        expect(response).to have_http_status(:unauthorized)
        expect(response.headers["WWW-Authenticate"]).to eq("Bearer")
        json["error"].except("request_id")
      end
      expect(bodies.uniq.size).to eq(1)
    end

    it "does not accept a key in the query string or a signed-in session instead of a bearer token" do
      sign_in workspace.user(:owner)
      post "/api/v1/evaluate?token=#{token}&api_key=#{token}", params: { flag_key: flag.key }.to_json, headers: { "CONTENT_TYPE" => "application/json" }
      expect(response).to have_http_status(:unauthorized)
    end

    it "requires the scope for each endpoint" do
      _, evaluate_only = workspace.api_key("production", scopes: %w[evaluate])
      _, events_only = workspace.api_key("production", scopes: %w[events])

      evaluate(with: events_only)
      expect(response).to have_http_status(:forbidden)
      expect(json.dig("error", "code")).to eq("insufficient_scope")

      api_post "events", { events: [] }, token: evaluate_only
      expect(response).to have_http_status(:forbidden)
    end

    it "sets no cookie, and records use at most once a minute" do
      evaluate
      expect(response).to have_http_status(:ok)
      expect(response.headers["Set-Cookie"]).to be_nil
      first = ApiKey.where.not(last_used_at: nil).sole.last_used_at
      travel 10.seconds
      evaluate
      expect(ApiKey.where.not(last_used_at: nil).sole.last_used_at).to eq(first)
    end
  end

  describe "a single evaluation" do
    it "answers OFF until the flag is on, then follows the current version on the next request" do
      evaluate
      expect(json).to eq("value" => false, "variation_key" => "off", "reason" => "OFF", "version" => 1)

      workspace.configure(config, enabled: true, default_variation: "on")
      evaluate
      expect(json).to eq("value" => true, "variation_key" => "on", "reason" => "DEFAULT", "version" => 2)

      Flags::KillSwitch.call(config: config, membership: workspace.member(:release_manager), reason: "Errors in checkout")
      evaluate
      expect(json).to eq("value" => false, "variation_key" => "off", "reason" => "OFF", "version" => 3)
    end

    it "names the reason for rules, segments and rollouts" do
      segment = workspace.segment
      workspace.configure(config, enabled: true, default_weights: { "on" => 10_000, "off" => 0 }, rules: [
        rule("Beta", segment_condition(segment), { "variation" => "on" }),
        rule("Malaysia", condition("country", "in", %w[MY]), { "variation" => "off" })
      ])

      { { plan: "beta" } => "SEGMENT_MATCH", { country: "MY" } => "TARGET_MATCH", { country: "SG" } => "ROLLOUT" }.each do |context, reason|
        evaluate(context: context.merge(targeting_key: "user-1"))
        expect(json["reason"]).to eq(reason)
      end

      evaluate(context: { country: "SG" })
      expect(json.slice("reason", "variation_key")).to eq("reason" => "DEFAULT", "variation_key" => "off")
    end

    it "returns the caller's default for unknown flags, including flags of other projects" do
      other = TestWorkspace.new
      other.flag(key: "their-flag")

      [ "missing", "their-flag" ].each do |flag_key|
        evaluate(flag_key: flag_key, default: { "layout" => "old" })
        expect(json).to eq("value" => { "layout" => "old" }, "variation_key" => nil, "reason" => "FLAG_NOT_FOUND", "version" => nil)
      end
    end

    it "always uses the environment of the key, whatever the request says" do
      workspace.configure(workspace.config(flag, :staging), enabled: true, default_variation: "on")
      _, staging_token = workspace.api_key("staging")

      api_post "evaluate", { flag_key: flag.key, environment: "staging", project: "other", context: {} }, token: token
      expect(json["value"]).to be(false)
      evaluate(with: staging_token)
      expect(json["value"]).to be(true)
    end

    it "falls back to the caller's default in an archived project" do
      flag
      Workspaces::Projects.new(workspace.project, workspace.member(:owner)).archive!(confirmation: workspace.project.key)
      evaluate(default: "fallback")
      expect(json.slice("value", "reason")).to eq("value" => "fallback", "reason" => "FLAG_NOT_FOUND")
    end

    it "answers with the default and ERROR when an evaluation fails inside" do
      allow_any_instance_of(Evaluation::Evaluator).to receive(:call).and_raise("boom")
      evaluate(default: true)
      expect(response).to have_http_status(:ok)
      expect(json.slice("value", "reason")).to eq("value" => true, "reason" => "ERROR")
    end
  end

  describe "a batch" do
    it "keeps the order, mixes known and unknown flags and evaluates them against one context" do
      workspace.configure(config, enabled: true, rules: [ rule("Pro", condition("plan", "equals", "pro"), { "variation" => "on" }) ])
      api_post "evaluate/batch", { context: { plan: "pro" }, flags: [ { flag_key: "nope", default: 7 }, { flag_key: flag.key } ] }, token: token

      expect(json["results"].map { |result| result.values_at("flag_key", "value", "reason") }).to eq([ [ "nope", 7, "FLAG_NOT_FOUND" ], [ flag.key, true, "TARGET_MATCH" ] ])
    end

    it "accepts 100 flags and refuses more, none, or something else" do
      list = ->(size) { Array.new(size) { |index| { flag_key: "flag-#{index}" } } }
      api_post "evaluate/batch", { flags: list.call(100) }, token: token
      expect(response).to have_http_status(:ok)

      [ list.call(101), [], nil, "all", [ "new-checkout" ], [ { flag_key: 5 } ] ].each do |flags|
        api_post "evaluate/batch", { flags: flags }, token: token
        expect(response).to have_http_status(:unprocessable_content), "accepted #{flags.inspect.truncate(60)}"
      end
    end
  end

  describe "bad input" do
    before { flag }

    it "explains malformed JSON, missing fields and oversized bodies without echoing them" do
      api_post "evaluate", raw: '{"flag_key": "secret-value', token: token
      expect(response).to have_http_status(:bad_request)
      expect(response.body).not_to include("secret-value")

      [ {}, { flag_key: "" }, { flag_key: [ "a" ] }, { flag_key: "x" * 65 } ].each do |body|
        api_post "evaluate", body, token: token
        expect(response).to have_http_status(:unprocessable_content)
        expect(json.dig("error", "code")).to eq("invalid_request")
      end

      api_post "evaluate", { flag_key: flag.key, context: { note: "x" * 300.kilobytes } }, token: token
      expect(response).to have_http_status(:content_too_large)
    end

    it "refuses contexts that are nested, too large or not an object" do
      too_many = Array.new(51) { |index| [ "a#{index}", 1 ] }.to_h
      [ [], "text", { user: { id: 1 } }, { tags: [ 1 ] }, too_many, { note: "x" * 1025 }, { targeting_key: 5 }, { "bad name!" => 1 } ].each do |context|
        evaluate(context: context)
        expect(response).to have_http_status(:unprocessable_content), "accepted #{context.inspect.truncate(60)}"
        expect(json["reason"]).to eq("INVALID_CONTEXT")
      end
    end

    it "gives every error the same shape with a request id" do
      evaluate(with: "nope")
      expect(json["error"].keys).to contain_exactly("code", "message", "request_id")
      expect(json.dig("error", "request_id")).to eq(response.headers["X-Request-Id"])
    end
  end

  describe "metrics" do
    it "counts each evaluation by flag, variation and reason, and keeps nothing about the caller" do
      workspace.configure(config, enabled: true, default_variation: "on")
      3.times { evaluate(context: { targeting_key: "customer-778", email: "person@example.com" }) }
      evaluate(flag_key: "missing")

      bucket = EvaluationBucket.sole
      expect(bucket).to have_attributes(flag_config_id: config.id, variant_key: "on", reason: "DEFAULT", count: 3, error_count: 0)
      expect(bucket.attributes.values.join).not_to include("customer-778")
    end

    it "still answers when counting fails" do
      flag
      allow(EvaluationBucket).to receive(:increment!).and_raise(ActiveRecord::StatementTimeout)
      evaluate
      expect(response).to have_http_status(:ok)
      expect(json["reason"]).to eq("OFF")
    end

    it "counts telemetry once, however often it is delivered" do
      flag
      events = [ { event_id: "evt-000001", flag_key: flag.key, variation_key: "on", reason: "ROLLOUT" }, { event_id: "evt-000002", flag_key: "missing", variation_key: "on", reason: "ROLLOUT" } ]
      api_post "events", { events: events }, token: token
      expect(response).to have_http_status(:accepted)
      expect(json).to eq("accepted" => 1, "duplicates" => 0, "rejected" => 1)
      api_post "events", { events: events }, token: token
      expect(json).to eq("accepted" => 0, "duplicates" => 1, "rejected" => 1)
      expect(EvaluationBucket.sum(:count)).to eq(1)

      api_post "events", { events: Array.new(501) { {} } }, token: token
      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe "rate limits" do
    it "limits each key on its own and says when to retry" do
      flag
      _, other = workspace.api_key
      allow(Rack::Attack.throttles["api/key"]).to receive(:limit).and_return(2)

      with_rate_limits do
        2.times { evaluate }
        expect(response).to have_http_status(:ok)
        evaluate
        expect(response).to have_http_status(:too_many_requests)
        expect(json.dig("error", "code")).to eq("rate_limited")
        expect(response.headers["Retry-After"].to_i).to be_between(1, 60)

        evaluate(with: other)
        expect(response).to have_http_status(:ok)
      end
    end

    it "does not let someone who knows a key's prefix use up its allowance" do
      flag
      allow(Rack::Attack.throttles["api/key"]).to receive(:limit).and_return(2)
      with_rate_limits do
        5.times { evaluate(with: "#{token[0, 17]}#{'x' * 43}") }
        evaluate
        expect(response).to have_http_status(:ok)
      end
    end

    it "limits requests without a key by address" do
      with_rate_limits do
        60.times { post "/api/v1/evaluate" }
        expect(response).to have_http_status(:unauthorized)
        post "/api/v1/evaluate"
        expect(response).to have_http_status(:too_many_requests)
      end
    end
  end
end
