module Workspaces
  # Membership changes. Anything that could remove an owner locks the workspace
  # row first, so two owners cannot demote each other at the same moment and
  # leave nobody in charge.
  class Members
    def initialize(membership)
      @actor = membership
      @organization = membership.organization
    end

    # Returns [invitation, token]. The token is shown once and never stored.
    def invite!(email:, role:)
      invitation = @organization.invitations.new(email: email.to_s.strip, role: role, inviter: @actor.user, expires_at: Invitation::LIFETIME.from_now)
      Pundit.authorize(@actor, invitation, :create?)
      if @organization.users.exists?(email: invitation.email)
        raise DomainError::Invalid, "That person is already a member of this workspace."
      end

      token = SecureRandom.urlsafe_base64(32)
      invitation.token_digest = Invitation.digest(token)
      Invitation.transaction do
        # An expired invitation would otherwise block a new one for the address.
        @organization.invitations.open.where(email: invitation.email).where(expires_at: ..Time.current).update_all(revoked_at: Time.current)
        invitation.save!
        audit("invitation.created", invitation, after: { "role" => invitation.role })
      end
      [ invitation, token ]
    rescue ActiveRecord::RecordNotUnique
      raise DomainError::Invalid, "There is already an open invitation for that address."
    end

    def revoke!(invitation)
      Pundit.authorize(@actor, invitation, :destroy?)
      invitation.with_lock do
        raise DomainError::InvalidState, "That invitation is no longer open." if invitation.accepted_at || invitation.revoked_at

        invitation.update!(revoked_at: Time.current)
        audit("invitation.revoked", invitation)
      end
    end

    # Single use: the row lock means two simultaneous accepts cannot both win.
    def self.accept!(token:, user:)
      raise DomainError::InvalidState, "This demo account is shared. Sign in with an account of your own to accept." if Demo.shared?(user)

      Invitation.transaction do
        invitation = Invitation.lock.find_by(token_digest: Invitation.digest(token))
        raise DomainError::InvalidState, "This invitation is no longer valid. Ask for a new one." unless invitation&.usable?
        unless invitation.email.casecmp?(user.email)
          raise DomainError::InvalidState, "This invitation was sent to a different email address. Sign in with that address to accept it."
        end
        raise DomainError::InvalidState, "You are already a member of this workspace." if invitation.organization.memberships.exists?(user_id: user.id)

        membership = invitation.organization.memberships.create!(user: user, role: invitation.role)
        invitation.update!(accepted_at: Time.current)
        Audit.record!(organization: invitation.organization, actor: user, action: "invitation.accepted", resource: invitation,
          label: user.name, after: { "role" => invitation.role })
        membership
      end
    end

    def change_role!(target, role)
      raise DomainError::Invalid, "Choose a valid role." if Permissions::ROLES.exclude?(role)

      with_owner_protection(target, :update?, leaves_owner_role: role != "owner") do
        if role == "owner" && !@actor.owner?
          raise Pundit::NotAuthorizedError, "only an owner can make someone an owner"
        end

        before = target.role
        target.update!(role: role)
        audit("membership.role_changed", target, before: { "role" => before }, after: { "role" => role })
      end
    end

    def remove!(target)
      with_owner_protection(target, :destroy?, leaves_owner_role: true) do
        audit("membership.removed", target, before: { "role" => target.role })
        FeatureFlag.where(owner_id: target.user_id, project_id: @organization.projects.select(:id)).update_all(owner_id: nil)
        target.destroy!
      end
    end

    private

    def with_owner_protection(target, permission, leaves_owner_role:)
      Organization.transaction do
        @organization.lock!
        @actor.reload
        target.reload
        Pundit.authorize(@actor, target, permission)
        if target.owner? && leaves_owner_role && @organization.memberships.owners.count == 1
          raise DomainError::InvalidState, "A workspace needs at least one owner. Make someone else an owner first."
        end

        yield
      end
    end

    def audit(action, resource, **changes)
      label = resource.is_a?(Membership) ? resource.user.name : "Invitation #{resource.id}"
      Audit.record!(organization: @organization, actor: @actor.user, action: action, resource: resource, label: label, **changes)
    end
  end
end
