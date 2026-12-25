require "rails_helper"

RSpec.describe "Web security" do
  let(:workspace) { TestWorkspace.new }
  let(:owner) { workspace.user(:owner) }
  let(:base) { environment_path_for(workspace, :staging) }

  it "refuses every kind of write without a CSRF token" do
    flag = workspace.flag
    ActionController::Base.allow_forgery_protection = true
    writes = [ [ :post, "#{base}/flags/#{flag.key}/toggle" ], [ :patch, "#{base}/flags/#{flag.key}/targeting" ], [ :post, "#{base}/flags/#{flag.key}/kill" ], [ :post, "#{base}/api-keys" ],
      [ :post, "#{workspace_path_for(workspace)}/invitations" ], [ :patch, "/profile" ], [ :delete, "/sign-out" ], [ :post, "/sign-in" ], [ :post, "/sign-up" ], [ :post, "/password" ] ]
    accepted = writes.reject do |verb, path|
      path.start_with?("/sign-in", "/sign-up", "/password") ? sign_out(:user) : sign_in(owner)
      public_send(verb, path, params: { authenticity_token: "forged" })
      response.status == 422
    end
    expect(accepted).to eq([])
    expect(workspace.config(flag, :staging).current_version.version_number).to eq(1)
  ensure
    ActionController::Base.allow_forgery_protection = false
  end

  it "sends a strict content security policy with a fresh nonce and no inline allowances" do
    sign_in owner
    get "#{base}/flags"
    policy = response.headers["Content-Security-Policy"]
    expect(policy).to include("default-src 'self'", "object-src 'none'", "frame-ancestors 'none'", "form-action 'self'")
    expect(policy).not_to include("unsafe-inline", "unsafe-eval", "http:", "*")
    nonce = policy[/script-src 'self' 'nonce-([^']+)'/, 1]
    expect(response.body.scan(/<script[^>]*>/)).to all(include(%(nonce="#{nonce}")))
    { "X-Content-Type-Options" => "nosniff", "Referrer-Policy" => "same-origin", "Cache-Control" => "no-store, no-transform", "X-Frame-Options" => "DENY" }.each do |name, value|
      expect(response.headers[name]).to eq(value)
    end

    reset!
    sign_in owner
    get "#{base}/flags"
    expect(response.headers["Content-Security-Policy"]).not_to include(nonce)
  end

  it "asks proxies not to rewrite pages, signed in or not" do
    [ "/sign-in", "/no-such-page" ].each do |path|
      get path
      expect(response.media_type).to eq("text/html")
      expect(response.headers["Cache-Control"]).to end_with("no-transform")
    end

    get "/health/ready"
    expect(response.headers["Cache-Control"]).not_to include("no-transform")
  end

  it "has no inline styles or event handlers that the policy would block" do
    workspace.flag
    sign_in owner
    %w[flags flags/new flags/new-checkout flags/new-checkout/targeting analytics segments/new api-keys/new].each do |page|
      get "#{base}/#{page}"
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to match(/<[^>]+\s(style|on[a-z]+)=/)
    end
  end

  it "shows hostile text as text everywhere it can appear" do
    attack = %("><script>alert(1)</script><img src=x onerror=alert(2)>)
    flag = workspace.flag(key: "hostile", description: attack, tags: [ "tag" ])
    flag.update!(name: attack.first(120))
    workspace.organization.update!(name: attack.first(80))
    owner.update!(name: attack)
    staging = workspace.config(flag, :staging)
    workspace.configure(staging, enabled: true, rules: [ rule(attack, condition("plan", "equals", attack), { "variation" => "on" }, id: "r1") ])
    segment = workspace.segment(key: "hostile", conditions: [ condition("plan", "equals", attack) ])
    production = workspace.config(flag, :production)
    request = Releases::ChangeRequestWorkflow.propose!(config: production, membership: workspace.member(:owner), base_version_id: production.current_version_id, reason: attack) { |snapshot| snapshot.merge("enabled" => true) }

    sign_in owner
    paths = [ "", "/targeting", "/variations", "/history", "/history/2", "/analytics" ].map { |tab| "#{base}/flags/hostile#{tab}" } +
      [ base, "#{base}/flags?q=#{CGI.escape(attack)}", "#{base}/segments", "#{base}/segments/#{segment.key}", "#{base}/releases", "#{environment_path_for(workspace, :production)}/changes/#{request.id}",
        "#{workspace_path_for(workspace)}/members", "#{workspace_path_for(workspace)}/audit-log?q=#{CGI.escape(attack)}", "#{workspace_path_for(workspace)}/settings", "/profile" ]
    paths.each do |path|
      get path
      expect(response).to have_http_status(:ok), path
      expect(response.body).not_to include("<script>alert", "<img src=x"), path
    end
  end

  it "treats SQL in search fields and ids as plain text" do
    workspace.flag
    sign_in owner
    [ "' OR 1=1 --", "%", "\\", "'; DROP TABLE users; --" ].each do |text|
      %w[flags segments].each do |page|
        get "#{base}/#{page}", params: { q: text, tag: text, type: text, state: text, lifecycle: text, page: text }
        expect(response).to have_http_status(:ok)
        expect(response.body).not_to include("/flags/new-checkout\"") if page == "flags"
      end
      get "#{workspace_path_for(workspace)}/audit-log", params: { q: text, area: text, actor: text, from: text, to: text, page: text }
      expect(response).to have_http_status(:ok)
    end
    get "#{base}/api-keys/1%20OR%201=1/rotate"
    expect(response).to have_http_status(:not_found)
    expect(User.count).to be_positive
  end

  it "survives parameters of the wrong shape" do
    flag = workspace.flag
    sign_in owner
    broken = [ {}, { segment: { key: "a", name: "A" } }, { flag: "text" }, { flag: [ 1 ] }, { targeting: "text", base_version_id: { a: 1 } }, { targeting: { rules: "text", default_weights: [ 1 ] } }, { targeting: { rules: { "0" => "x", "1" => { conditions: "y" } } } },
      { conditions: "x", segment: { key: [ 1 ] } }, { steps: "x" }, { variations: "x", flag: { key: "a", value_type: "nope", name: "x" } }, { api_key: { name: { a: 1 }, scopes: "x" } }, { invitation: { email: [ "a" ], role: { a: 1 } } } ]
    broken.each do |params|
      [ [ :post, "#{base}/flags" ], [ :patch, "#{base}/flags/#{flag.key}" ], [ :patch, "#{base}/flags/#{flag.key}/targeting" ], [ :post, "#{base}/flags/#{flag.key}/preview" ], [ :post, "#{base}/flags/#{flag.key}/toggle" ],
        [ :post, "#{base}/segments" ], [ :post, "#{base}/rollouts?flag=#{flag.key}" ], [ :post, "#{base}/api-keys" ], [ :post, "#{workspace_path_for(workspace)}/invitations" ] ].each do |verb, path|
        public_send(verb, path, params: params)
        expect(response.status).to be < 500, "#{verb} #{path} with #{params}"
      end
    end
  end

  it "survives forms whose single values arrive as lists" do
    flag = workspace.flag
    sign_in owner
    version = [ workspace.config(flag, :staging).current_version_id ]
    { "toggle" => { enabled: "true" }, "kill" => {}, "rollback" => { number: [ 1 ] }, "copy" => { copy: %w[state] }, "archive" => { confirmation: [ flag.key ] } }.each do |action, values|
      post "#{base}/flags/#{flag.key}/#{action}", params: { base_version_id: version, source_version_id: version, reason: [ "x" ], **values }
      expect(response.status).to be < 500, "#{action}: #{response.status}"
    end
    [ "#{base}/flags?page[]=2", "#{base}/flags/#{flag.key}/copy?from[]=development", "#{workspace_path_for(workspace)}/audit-log?q[]=x&page[a]=1" ].each do |path|
      get path
      expect(response).to have_http_status(:ok), path
    end
    expect(workspace.config(flag, :staging).current_version.version_number).to eq(1)
  end

  describe "API key secrets" do
    it "shows the secret once and stores only a digest" do
      sign_in owner
      post "#{base}/api-keys", params: { api_key: { name: "Web", scopes: %w[evaluate], expires_in: "90" } }
      expect(response).to have_http_status(:created)
      expect(response.headers["Cache-Control"]).to eq("no-store, no-transform")
      token = response.body[/fgk_[a-z0-9]{12}_[A-Za-z0-9_-]{43}/]
      secret = token.split("_", 3).last

      get "#{base}/api-keys"
      expect(response.body).not_to include(secret)
      stored = [ ApiKey, AuditEvent, OutboxEvent ].flat_map { |model| model.all.map { |record| record.attributes.to_json } }.join
      expect(stored).not_to include(secret)
      expect(ApiKey.sole).to have_attributes(secret_digest: ApiKey.digest(secret), expires_at: be_within(1.minute).of(90.days.from_now))
    end

    it "rotates with a grace period and revokes at once" do
      key, token = workspace.api_key(:staging)
      sign_in owner
      post "#{base}/api-keys/#{key.id}/rotate", params: { grace: "1" }
      replacement = response.body[/fgk_[a-z0-9]{12}_[A-Za-z0-9_-]{43}/]
      expect([ token, replacement ].map { |value| ApiKey.authenticate(value) }).to all(be_present)
      travel 61.minutes do
        expect(ApiKey.authenticate(token)).to be_nil
        expect(ApiKey.authenticate(replacement)).to be_present
      end
      post "#{base}/api-keys/#{ApiKey.last.id}/revoke"
      expect(ApiKey.authenticate(replacement)).to be_nil
    end
  end

  it "keeps passwords, tokens and evaluation contexts out of the logs" do
    log = StringIO.new
    previous = Rails.logger
    flag = workspace.flag
    _, token = workspace.api_key(:staging)
    Rails.logger = ActionController::Base.logger = ActionController::API.logger = ActiveRecord::Base.logger = ActiveSupport::Logger.new(log)
    post "/sign-in", params: { user: { email: owner.email, password: attributes_for(:user)[:password] } }
    api_post "evaluate", { flag_key: flag.key, context: { targeting_key: "customer-9917", plan: "pro" }, default: "private-default" }, token: token
    post "#{base}/flags/#{flag.key}/preview", params: { context: '{"targeting_key":"customer-9918"}' }

    expect(log.string).to include("EvaluationsController", "SessionsController")
    expect(log.string).not_to include(attributes_for(:user)[:password])
    expect(log.string).not_to include(token.split("_", 3).last)
    expect(log.string).not_to match(/customer-991[78]|private-default/)
  ensure
    Rails.logger = ActionController::Base.logger = ActionController::API.logger = ActiveRecord::Base.logger = previous
  end

  it "limits sign-in attempts per address and per account" do
    with_rate_limits do
      10.times { post "/sign-in", params: { user: { email: "someone@example.com", password: "wrong" } } }
      expect(response).to have_http_status(:unprocessable_content)
      post "/sign-in", params: { user: { email: " SOMEONE@example.com", password: "wrong" } }
      expect(response).to have_http_status(:too_many_requests)
      post "/sign-in", params: { user: { email: "other@example.com", password: "wrong" } }
      expect(response).to have_http_status(:unprocessable_content)
      9.times { |index| post "/sign-in", params: { user: { email: "other#{index}@example.com", password: "wrong" } } }
      expect(response).to have_http_status(:too_many_requests)
    end
  end

  it "does not redirect to another site after sign-in" do
    get "/sign-in", headers: { "HTTP_REFERER" => "https://evil.example/" }
    post "/sign-in?user_return_to=https://evil.example/", params: { user: { email: owner.email, password: attributes_for(:user)[:password] } }
    expect(URI(response.location).host).to eq("www.example.com")
  end

  it "reports health without details" do
    get "/health/live"
    expect(response).to have_http_status(:ok)
    get "/health/ready"
    expect(json).to eq("status" => "ok")
    allow(ActiveRecord::Base).to receive(:connection_pool).and_raise(ActiveRecord::ConnectionNotEstablished, "host=db user=featuregate")
    get "/health/ready"
    expect(response).to have_http_status(:service_unavailable)
    expect(response.body).not_to include("featuregate")
  end
end
