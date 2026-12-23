module Flags
  # Metadata edits, archive and restore, and changes to the variation list.
  class Lifecycle
    # Every variation a snapshot can currently hand out.
    def self.served_keys(snapshot)
      served = ->(weights) { weights.to_h.select { |_, points| points.positive? }.keys }
      keys = [ snapshot["off_variation"], snapshot["default_variation"], *served.call(snapshot["default_weights"]) ]
      snapshot["rules"].each { |rule| keys.concat([ rule["serve"]["variation"], *served.call(rule["serve"]["weights"]) ]) }
      keys.compact.uniq
    end

    def initialize(flag, membership)
      @flag = flag
      @membership = membership
    end

    def update!(attributes)
      Pundit.authorize(@membership, @flag, :update?)
      raise DomainError::InvalidState, "Restore this flag before editing it." if @flag.archived?

      @flag.assign_attributes(attributes)
      raise DomainError::Invalid, "Use Archive to archive a flag." if @flag.archived?

      before = @flag.changes_to_save.transform_values(&:first)
      FeatureFlag.transaction do
        @flag.save!
        audit("feature_flag.updated", before: before, after: @flag.attributes.slice(*before.keys)) if before.any?
      end
    end

    # A production flag has to be turned off first, through review or the kill
    # switch. Otherwise archiving would be a way around production approval.
    def archive!(confirmation:)
      Pundit.authorize(@membership, @flag, :archive?)
      raise DomainError::Invalid, "Type the flag key to confirm." if confirmation != @flag.key

      FeatureFlag.transaction do
        configs = lock_configs
        raise DomainError::InvalidState, "This flag is already archived." if @flag.archived?
        if configs.any? { |config| config.production? && config.enabled? }
          raise DomainError::InvalidState, "Turn this flag off in production before archiving it."
        end

        configs.each { |config| close_open_work(config) }
        previous = @flag.lifecycle
        @flag.update!(lifecycle: "archived", archived_at: Time.current)
        audit("feature_flag.archived", before: { "lifecycle" => previous }, after: { "lifecycle" => "archived" })
      end
    end

    # Comes back switched off everywhere except where it was already on, which
    # by the rule above is never production.
    def restore!
      Pundit.authorize(@membership, @flag, :archive?)
      FeatureFlag.transaction do
        lock_configs
        raise DomainError::InvalidState, "This flag is not archived." unless @flag.archived?

        @flag.update!(lifecycle: "active", archived_at: nil)
        audit("feature_flag.restored", before: { "lifecycle" => "archived" }, after: { "lifecycle" => "active" })
      end
    end

    def add_variation!(key:, name:, value:)
      Pundit.authorize(@membership, @flag, :update?)
      raise DomainError::InvalidState, "A boolean flag always has exactly two variations." if @flag.boolean?
      raise DomainError::InvalidState, "Restore this flag before editing it." if @flag.archived?

      FeatureFlag.transaction do
        @flag.lock!
        if @flag.flag_variations.available.count >= FlagVariation::MAX_PER_FLAG
          raise DomainError::Invalid, "A flag can have at most #{FlagVariation::MAX_PER_FLAG} variations."
        end

        position = @flag.flag_variations.maximum(:position).to_i + 1
        variation = @flag.flag_variations.create!(key: key, name: name, value: value, position: position)
        audit("flag_variation.created", after: { "key" => variation.key })
        variation
      end
    end

    # Unreferenced variations are deleted. Referenced ones are archived so that
    # old versions keep resolving, and only once nothing current serves them.
    def remove_variation!(variation)
      Pundit.authorize(@membership, @flag, :update?)
      raise DomainError::InvalidState, "A boolean flag always has exactly two variations." if @flag.boolean?

      FeatureFlag.transaction do
        configs = lock_configs
        serving = configs.select { |config| self.class.served_keys(config.snapshot).include?(variation.key) }
        if serving.any?
          names = serving.map { |config| config.environment.name }.to_sentence
          raise DomainError::InvalidState, "\"#{variation.key}\" is still served in #{names}. Stop serving it there first."
        end

        referenced = variation.referenced?
        referenced ? variation.update!(archived_at: Time.current) : variation.destroy!
        audit(referenced ? "flag_variation.archived" : "flag_variation.deleted", before: { "key" => variation.key })
      end
    end

    private

    def lock_configs
      @flag.lock!
      @flag.flag_configs.includes(:environment, :current_version).order(:id).lock("FOR UPDATE OF flag_configs").to_a
    end

    def close_open_work(config)
      config.change_requests.open.find_each { |request| request.update!(state: "stale") }
      config.rollout_plans.open.find_each do |plan|
        Releases::RolloutWorkflow.close!(plan, state: "cancelled", note: "Flag archived", actor: @membership.user)
      end
    end

    def audit(action, before: {}, after: {})
      Audit.record!(organization: @flag.organization, actor: @membership.user, action: action, resource: @flag, project: @flag.project, before: before, after: after)
    end
  end
end
