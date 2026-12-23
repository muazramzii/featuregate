require "rails_helper"

RSpec.describe "Accounts and invitations" do
  let(:workspace) { TestWorkspace.new }
  let(:password) { "a long enough password" }

  def sign_up(email:, name: "New Person") = post("/sign-up", params: { user: { name: name, email: email, password: password, password_confirmation: password } })

  def invite(email: "new.person@example.com", role: "developer")
    sign_in workspace.user(:owner)
    post "#{workspace_path_for(workspace)}/invitations", params: { invitation: { email: email, role: role } }
    sign_out :user
    ActionMailer::Base.deliveries.last.body.to_s[/\/invitation\?token=(\S+)/, 1]
  end

  it "takes a new person from sign-up to a workspace with three environments" do
    sign_up(email: "founder@example.com")
    follow_redirect! while response.redirect?
    expect(response.body).to include("workspace")

    post "/onboarding", params: { onboarding: { name: "Rimba Works", project_name: "Web shop" } }
    organization = Organization.find_by!(name: "Rimba Works")
    expect(organization.memberships.sole).to have_attributes(role: "owner", user: User.find_by!(email: "founder@example.com"))
    expect(organization.projects.sole.environments.pluck(:kind)).to eq(%w[development staging production])
    follow_redirect! while response.redirect?
    expect(response).to have_http_status(:ok)
  end

  it "refuses short passwords and does not reveal which addresses have an account" do
    post "/sign-up", params: { user: { name: "A", email: "a@example.com", password: "short", password_confirmation: "short" } }
    expect(response).to have_http_status(:unprocessable_content)

    known = workspace.user(:owner).email
    pages = [ known, "nobody@example.com" ].map do |email|
      post "/password", params: { user: { email: email } }
      follow_redirect!
      response.body[/role="status".*?<\/div>/m]
    end
    expect(pages.uniq.size).to eq(1)
    failures = [ known, "nobody@example.com" ].map do |email|
      post "/sign-in", params: { user: { email: email, password: "wrong password here" } }
      [ response.status, response.body.scan(/Invalid[^<]*/) ]
    end
    expect(failures.uniq.size).to eq(1)
  end

  it "resets a password with a link that works once and ends other sessions" do
    user = workspace.user(:developer)
    other_browser = open_session
    other_browser.post "/sign-in", params: { user: { email: user.email, password: attributes_for(:user)[:password] } }
    other_browser.get "/profile"
    expect(other_browser.response).to have_http_status(:ok)

    post "/password", params: { user: { email: user.email } }
    token = ActionMailer::Base.deliveries.last.body.to_s[/reset_password_token=([^\s&]+)/, 1]
    put "/password", params: { user: { reset_password_token: token, password: password, password_confirmation: password } }
    expect(user.reload.valid_password?(password)).to be(true)

    other_browser.get "/profile"
    expect(other_browser.response.location).to end_with("/sign-in")
    reset!
    put "/password", params: { user: { reset_password_token: token, password: "another long password", password_confirmation: "another long password" } }
    expect(response).to have_http_status(:unprocessable_content)
    expect(user.reload.valid_password?(password)).to be(true)
  end

  it "locks an account after ten wrong passwords" do
    user = workspace.user(:developer)
    10.times { post "/sign-in", params: { user: { email: user.email, password: "wrong password here" } } }
    post "/sign-in", params: { user: { email: user.email, password: attributes_for(:user)[:password] } }
    expect(response).to have_http_status(:unprocessable_content)
    travel 16.minutes
    post "/sign-in", params: { user: { email: user.email, password: attributes_for(:user)[:password] } }
    expect(response).to have_http_status(:see_other)
  end

  describe "invitations" do
    it "brings an invited person back to the invitation after sign-up and joins them with the invited role" do
      token = invite
      get "/invitation", params: { token: token }
      expect(response.body).to include(ERB::Util.h(workspace.organization.name))
      sign_up(email: "new.person@example.com")
      expect(response).to redirect_to("/invitation?token=#{token}")
      post "/invitation", params: { token: token }
      expect(workspace.organization.memberships.joins(:user).find_by!(users: { email: "new.person@example.com" }).role).to eq("developer")

      post "/invitation", params: { token: token }
      follow_redirect! while response.redirect?
      expect(workspace.organization.memberships.count).to eq(2)
    end

    it "refuses a stolen, expired or revoked link" do
      token = invite
      stranger = create(:user)
      sign_in stranger
      expect { post "/invitation", params: { token: token } }.not_to change(Membership, :count)

      invited = create(:user, email: "new.person@example.com")
      sign_in invited
      travel 8.days
      reset!
      sign_in invited
      get "/invitation", params: { token: token }
      expect(response).to have_http_status(:not_found)
      expect { post "/invitation", params: { token: token } }.not_to change(Membership, :count)

      token = invite
      Workspaces::Members.new(workspace.member(:owner)).revoke!(Invitation.order(:id).last)
      sign_in invited
      expect { post "/invitation", params: { token: token } }.not_to change(Membership, :count)
    end

    it "never writes the token to the database, the logs or the jobs table" do
      expect(ActionMailer::Base.logger).to be_nil
      log = StringIO.new
      logger = ActiveSupport::Logger.new(log)
      previous = Rails.logger
      Rails.logger = ActionController::Base.logger = ActiveRecord::Base.logger = logger
      token = invite
      get "/invitation", params: { token: token }
      Rails.logger = ActionController::Base.logger = ActiveRecord::Base.logger = previous

      expect(log.string).to include("InvitationsController")
      expect(log.string).not_to include(token)
      expect(Invitation.last.attributes.values.map(&:to_s)).not_to include(token)
      expect(AuditEvent.all.map { |event| event.attributes.to_json }.join).not_to include(token)
      expect(enqueued_jobs.to_json).not_to include(token)
    end

    it "keeps the invitation and says so when the mail server fails" do
      allow_any_instance_of(ActionMailer::MessageDelivery).to receive(:deliver_now).and_raise(Errno::ECONNREFUSED)
      sign_in workspace.user(:owner)
      post "#{workspace_path_for(workspace)}/invitations", params: { invitation: { email: "x@example.com", role: "viewer" } }
      follow_redirect!
      expect(response.body).to include("No email was sent", "/invitation?token=")
      expect(Invitation.open.count).to eq(1)
    end
  end
end
