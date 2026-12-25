require "rails_helper"

RSpec.describe "Demo accounts on the sign-in page" do
  let(:workspace) { TestWorkspace.new }
  let(:base) { workspace_path_for(workspace) }
  let(:password) { attributes_for(:user)[:password] }
  let(:priya) { workspace.user(:developer) }

  before do
    stub_const("Demo::SLUG", workspace.organization.slug)
    allow(Demo).to receive(:password).and_return(password)
    workspace.organization.update!(settings: workspace.organization.settings.merge("demo" => true))
    workspace.user(:owner).update!(name: "Aisyah Rahman", email: "aisyah@meranti.example")
    priya.update!(name: "Priya Nair", email: "priya@meranti.example")
  end

  def make_public = allow(Demo).to receive(:public?).and_return(true)

  it "shows nothing about them on an ordinary installation" do
    get "/sign-in"
    expect(response.body).not_to include("demo account", "priya@meranti.example", password)
  end

  it "has no built-in password in production" do
    allow(Rails.env).to receive(:production?).and_return(true)
    allow(Demo).to receive(:password).and_call_original
    expect { Demo.password }.to raise_error(KeyError, /DEMO_PASSWORD/)
  end

  context "when the demo is public" do
    before { make_public }

    it "lists the accounts with their password, and one press signs in" do
      get "/sign-in"
      page = Nokogiri::HTML5(response.body)
      panel = page.at_css("section[aria-labelledby=demo_accounts]")
      expect(panel.at_css("code").text).to eq(password)
      expect(panel.css("li").map { |row| row.text.squish }).to match([ /Priya Nair, Developer priya@meranti.example/, /Aisyah Rahman, Owner aisyah@meranti.example/ ])

      fields = panel.at_css("li form").css("input").filter_map { |input| [ input["name"], input["value"] ] if input["name"] }.to_h
      post "/sign-in", params: fields
      follow_redirect! while response.redirect?
      expect(response.body).to include("Account: Priya Nair", "Every visitor shares it")
    end

    it "leaves out members with another password or address" do
      workspace.user(:viewer)
      priya.update_columns(encrypted_password: User.new(password: "something else entirely").encrypted_password)
      get "/sign-in"
      expect(response.body.scan(/Sign in as [^"]+/)).to eq([ "Sign in as Aisyah Rahman" ])
    end

    it "keeps the name and password of a shared account" do
      sign_in priya
      get "/profile"
      expect(response.body).to include("Every visitor shares this demo account")
      expect(response.body).not_to include("Change your password")

      patch "/profile", params: { user: { name: "Someone Else", theme: "dark" } }
      expect(response).to have_http_status(:unprocessable_content)
      patch "/profile/password", params: { user: { current_password: password, password: "a new long password", password_confirmation: "a new long password" } }
      expect(response).to have_http_status(:unprocessable_content)
      token = priya.send(:set_reset_password_token)
      sign_out :user
      put "/password", params: { user: { reset_password_token: token, password: "a new long password", password_confirmation: "a new long password" } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(priya.reload).to have_attributes(name: "Priya Nair", theme: "system")
      expect(priya.valid_password?(password)).to be(true)

      sign_in priya
      patch "/profile", params: { user: { theme: "dark" } }
      expect(priya.reload.theme).to eq("dark")
    end

    it "locks members, projects and settings, and nothing else" do
      sign_in workspace.user(:owner)
      requests = {
        "invite" => -> { post "#{base}/invitations", params: { invitation: { email: "x@example.com", role: "viewer" } } },
        "change a role" => -> { patch "#{base}/members/#{workspace.member(:developer).id}", params: { membership: { role: "viewer" } } },
        "remove a member" => -> { delete "#{base}/members/#{workspace.member(:developer).id}" },
        "create a project" => -> { post "#{base}/projects", params: { project: { name: "P", key: "p" } } },
        "change settings" => -> { patch "#{base}/settings", params: { organization: { name: "Other", audit_retention_days: 7, metrics_retention_days: 7, stale_after_days: 7 } } },
        "purge the audit log" => -> { post "#{base}/settings/purge_audit", params: { confirmation: workspace.organization.name } }
      }
      expect(requests.transform_values { |request| request.call }).to eq(requests.transform_values { 403 })
      get "#{base}/settings"
      expect(response.body).to include("every visitor shares this demo")

      post "#{environment_path_for(workspace, :staging)}/flags", params: { flag: { key: "a-try", name: "A try", value_type: "boolean", lifecycle: "active" } }
      expect(workspace.project.feature_flags.pluck(:key)).to eq([ "a-try" ])
    end

    it "keeps shared accounts out of other workspaces" do
      sign_in priya
      expect { post "/onboarding", params: { onboarding: { name: "Mine", project_name: "Shop" } } }.not_to change(Organization, :count)
      expect(response).to redirect_to("/")

      other = TestWorkspace.new
      _, token = Workspaces::Members.new(other.member(:owner)).invite!(email: priya.email, role: "viewer")
      expect { post "/invitation", params: { token: token } }.not_to change(Membership, :count)
    end

    it "changes nothing for other workspaces" do
      other = TestWorkspace.new
      sign_in other.user(:owner)
      patch "/profile", params: { user: { name: "New Name", theme: "light" } }
      expect(other.user(:owner).reload.name).to eq("New Name")
      post "#{workspace_path_for(other)}/invitations", params: { invitation: { email: "x@example.com", role: "viewer" } }
      expect(other.organization.invitations.count).to eq(1)
    end

    it "is not locked by wrong guesses or by many visitors" do
      with_rate_limits do
        12.times { post "/sign-in", params: { user: { email: priya.email, password: "wrong password here" } } }
        expect(response).to have_http_status(:unprocessable_content)
        post "/sign-in", params: { user: { email: priya.email, password: password } }
        expect(response).to have_http_status(:see_other)
        sign_out :user
        8.times { post "/sign-in", params: { user: { email: priya.email, password: "wrong password here" } } }
        expect(response).to have_http_status(:too_many_requests)
      end
    end
  end
end
