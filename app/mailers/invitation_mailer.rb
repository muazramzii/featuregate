class InvitationMailer < ApplicationMailer
  # Always send this with deliver_now: a queued job would write the link, and
  # the token inside it, to the jobs table.
  def invite(invitation, url)
    @invitation = invitation
    @url = url
    mail to: invitation.email, subject: "Join #{invitation.organization.name} on FeatureGate"
  end
end
