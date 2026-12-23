module Workspaces
  # Issue, rotate and revoke environment credentials. Methods that create a key
  # return [api_key, token]; the token exists only in that return value.
  class ApiKeys
    def initialize(membership)
      @membership = membership
    end

    def issue!(environment:, name:, scopes:, expires_at: nil, rotated_from: nil)
      key, token = ApiKey.build_with_token(environment: environment, name: name, scopes: scopes, expires_at: expires_at,
        created_by: @membership.user, rotated_from: rotated_from)
      Pundit.authorize(@membership, key, :create?)
      raise DomainError::Invalid, "Expiry must be in the future." if expires_at&.past?

      ApiKey.transaction do
        key.save!
        audit(rotated_from ? "api_key.rotated" : "api_key.created", key, after: { "prefix" => key.public_prefix, "scopes" => key.scopes })
      end
      [ key, token ]
    end

    # The old key keeps working for the grace period so that services can be
    # updated without downtime. A grace period of zero revokes it immediately.
    def rotate!(key, grace: 0.seconds)
      Pundit.authorize(@membership, key, :update?)
      ApiKey.transaction do
        key.lock!
        raise DomainError::InvalidState, "Only an active key can be rotated." unless key.status == "active"

        original_expiry = key.expires_at
        if grace.zero?
          key.update!(revoked_at: Time.current)
        else
          key.update!(expires_at: [ original_expiry, grace.from_now ].compact.min)
        end
        issue!(environment: key.environment, name: key.name, scopes: key.scopes, expires_at: original_expiry, rotated_from: key)
      end
    end

    def revoke!(key)
      Pundit.authorize(@membership, key, :destroy?)
      key.with_lock do
        raise DomainError::InvalidState, "This key is already revoked." if key.revoked_at

        key.update!(revoked_at: Time.current)
        audit("api_key.revoked", key, before: { "prefix" => key.public_prefix })
      end
    end

    private

    def audit(action, key, **changes)
      Audit.record!(organization: key.organization, actor: @membership.user, action: action, resource: key, project: key.project,
        environment: key.environment, label: key.name, **changes)
    end
  end
end
