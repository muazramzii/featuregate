class InvitationsController < WorkspaceController
  def create
    attributes = params.expect(invitation: %i[email role])
    authorize current_organization.invitations.new(role: attributes[:role])
    invitation, token = Workspaces::Members.new(current_membership).invite!(email: attributes[:email], role: attributes[:role])
    url = invitation_acceptance_url(token: token, org_slug: nil, project_key: nil, env_key: nil)
    sent = deliver(invitation, url)
    # Kept in the encrypted session for one request: the token is not stored.
    flash[:invite_url] = url
    redirect_to members_path, notice: "Invitation created for #{invitation.email}. #{sent ? 'Copy the link below if the email does not arrive.' : 'No email was sent, so share the link below yourself.'}"
  rescue ActiveRecord::RecordInvalid => error
    redirect_to members_path, alert: error.record.errors.full_messages.to_sentence
  end

  def destroy
    invitation = current_organization.invitations.find(params[:id])
    authorize invitation
    Workspaces::Members.new(current_membership).revoke!(invitation)
    redirect_to members_path, notice: "Invitation revoked.", status: :see_other
  end

  private

  # The inviter sees the link either way, so a mail server problem should not
  # lose the invitation.
  def deliver(invitation, url)
    return false unless ActionMailer::Base.perform_deliveries

    InvitationMailer.invite(invitation, url).deliver_now
    true
  rescue StandardError => error
    Rails.error.report(error, handled: true)
    false
  end
end
