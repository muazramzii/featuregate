module Workspaces
  class Projects
    def initialize(project, membership)
      @project = project
      @membership = membership
    end

    def update!(attributes)
      Pundit.authorize(@membership, @project, :update?)
      @project.assign_attributes(attributes)
      before = @project.changes_to_save.transform_values(&:first)
      Project.transaction do
        @project.save!
        audit("project.updated", before: before, after: @project.attributes.slice(*before.keys)) if before.any?
      end
    end

    # Archived projects answer every evaluation with the caller's fallback, so
    # nothing may still be on in production.
    def archive!(confirmation:)
      Pundit.authorize(@membership, @project, :archive?)
      raise DomainError::Invalid, "Type the project key to confirm." if confirmation != @project.key

      Project.transaction do
        @project.lock!
        raise DomainError::InvalidState, "This project is already archived." if @project.archived?
        live = @project.flag_configs.joins(:environment, :feature_flag).merge(FeatureFlag.live)
          .where(enabled: true, environments: { production: true }).count
        if live.positive?
          raise DomainError::InvalidState, "#{live} #{'flag'.pluralize(live)} still on in production. Turn them off before archiving the project."
        end

        @project.update!(archived_at: Time.current)
        audit("project.archived")
      end
    end

    def restore!
      Pundit.authorize(@membership, @project, :archive?)
      Project.transaction do
        @project.lock!
        raise DomainError::InvalidState, "This project is not archived." unless @project.archived?

        @project.update!(archived_at: nil)
        audit("project.restored")
      end
    end

    # New environments get a switched-off configuration for every existing flag.
    def add_environment!(attributes)
      Pundit.authorize(@membership, @project, :update?)
      Project.transaction do
        @project.lock!
        environment = @project.environments.create!(**attributes, position: @project.environments.maximum(:position).to_i + 1)
        @project.feature_flags.includes(:flag_variations).find_each { |flag| Flags::Create.add_config!(flag, environment, actor: @membership.user) }
        Audit.record!(organization: @project.organization, actor: @membership.user, action: "environment.created", resource: environment,
          project: @project, environment: environment, after: { "key" => environment.key, "kind" => environment.kind })
        environment
      end
    end

    private

    def audit(action, **changes)
      Audit.record!(organization: @project.organization, actor: @membership.user, action: action, resource: @project, project: @project, **changes)
    end
  end
end
