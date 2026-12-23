module Workspaces
  # A workspace is useful only once it has a project and environments, so all of
  # them are created together or not at all.
  class Create
    DEFAULT_ENVIRONMENTS = [
      { key: "development", name: "Development", kind: "development" },
      { key: "staging", name: "Staging", kind: "staging" },
      { key: "production", name: "Production", kind: "production" }
    ].freeze

    def self.call(user:, name:, project_name:, project_key: nil)
      Organization.transaction do
        organization = Organization.create!(name: name, slug: Organization.available_slug(name))
        membership = organization.memberships.create!(user: user, role: "owner")
        Audit.record!(organization: organization, actor: user, action: "organization.created", resource: organization)
        create_project(membership: membership, attributes: { name: project_name, key: project_key.presence || project_name.to_s.parameterize })
        organization
      end
    end

    def self.create_project(membership:, attributes:)
      project = membership.organization.projects.new(attributes)
      Pundit.authorize(membership, project, :create?)
      Project.transaction do
        project.save!
        DEFAULT_ENVIRONMENTS.each_with_index { |environment, position| project.environments.create!(**environment, position: position) }
        Audit.record!(organization: membership.organization, actor: membership.user, action: "project.created", resource: project, project: project,
          after: { "key" => project.key, "environments" => DEFAULT_ENVIRONMENTS.pluck(:key) })
      end
      project
    end
  end
end
