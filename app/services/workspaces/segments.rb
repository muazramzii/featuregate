module Workspaces
  # Segment definitions are versioned. Flags pin the version they were reviewed
  # with, so revising a segment never changes a live flag by itself.
  class Segments
    def initialize(membership)
      @membership = membership
    end

    def create!(project:, attributes:, conditions:)
      segment = project.segments.new(attributes)
      Pundit.authorize(@membership, segment, :create?)
      raise DomainError::InvalidState, "Restore this project before adding segments." if project.archived?

      check!(conditions)
      Segment.transaction do
        segment.save!
        append(segment, 1, conditions)
        audit("segment.created", segment, after: { "version" => 1, "conditions" => summary(conditions) })
      end
      segment
    end

    # Name and description are plain metadata. Conditions add a version, and
    # only when they actually differ.
    def revise!(segment, attributes:, conditions:, base_version:)
      Pundit.authorize(@membership, segment, :update?)
      check!(conditions)
      segment.with_lock do
        raise DomainError::InvalidState, "Restore this segment before editing it." if segment.archived?

        latest = segment.segment_versions.order(:version_number).last
        raise DomainError::StaleVersion if latest.version_number != base_version

        segment.update!(attributes)
        changed = Snapshots::Checksum.of(latest.conditions) != Snapshots::Checksum.of(conditions)
        append(segment, latest.version_number + 1, conditions) if changed
        audit("segment.updated", segment, before: { "version" => latest.version_number, "conditions" => summary(latest.conditions) },
          after: { "version" => latest.version_number + (changed ? 1 : 0), "conditions" => summary(conditions) })
      end
      segment.segment_versions.reset
      segment
    end

    def archive!(segment)
      Pundit.authorize(@membership, segment, :archive?)
      segment.with_lock do
        raise DomainError::InvalidState, "This segment is already archived." if segment.archived?
        flags = segment.using_configs.pluck("feature_flags.key").uniq
        if flags.any?
          raise DomainError::InvalidState, "This segment is still used by #{flags.first(5).to_sentence}. Remove it from those rules first."
        end

        segment.update!(archived_at: Time.current)
        audit("segment.archived", segment)
      end
    end

    private

    def check!(conditions)
      errors = Snapshots::ConditionRules.new(conditions, segments_allowed: false).errors
      raise DomainError::Invalid, errors if errors.any?
    end

    def append(segment, number, conditions)
      segment.segment_versions.create!(version_number: number, conditions: conditions, created_by: @membership.user, created_at: Time.current)
    end

    def summary(conditions) = conditions.map { |condition| Snapshots::Describer.condition(condition, redact: true) }

    def audit(action, segment, **changes)
      Audit.record!(organization: segment.organization, actor: @membership.user, action: action, resource: segment, project: segment.project, **changes)
    end
  end
end
