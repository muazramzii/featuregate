module Flags
  # Creates the flag, its variations and one switched-off configuration per
  # environment in a single transaction.
  class Create
    BOOLEAN_VARIATIONS = [
      { key: "on", name: "On", value: true }, { key: "off", name: "Off", value: false }
    ].freeze

    def self.call(...) = new(...).call

    # variations: [{ key:, name:, value: }]; ignored for boolean flags.
    def initialize(project:, membership:, attributes:, variations: [])
      @project = project
      @membership = membership
      @attributes = attributes
      @variations = variations
    end

    def call
      flag = @project.feature_flags.new(@attributes)
      Pundit.authorize(@membership, flag, :create?)
      raise DomainError::InvalidState, "Restore this project before adding flags." if @project.archived?

      definitions = flag.boolean? ? BOOLEAN_VARIATIONS : @variations
      check_definitions!(definitions) if flag.value_type.present? && !flag.boolean?

      FeatureFlag.transaction do
        flag.save!
        definitions.each_with_index { |definition, position| flag.flag_variations.create!(**definition, position: position) }
        flag.flag_variations.reset
        @project.environments.each { |environment| Flags::Create.add_config!(flag, environment, actor: @membership.user) }
        Audit.record!(organization: @project.organization, actor: @membership.user, action: "feature_flag.created", resource: flag, project: @project,
          after: { "key" => flag.key, "value_type" => flag.value_type, "variations" => definitions.pluck(:key) })
      end
      flag
    end

    # Off serves the last variation and the default is also off, so a new flag
    # cannot change behaviour until someone decides that it should.
    def self.add_config!(flag, environment, actor:)
      config = flag.flag_configs.create!(project_id: flag.project_id, environment: environment)
      resting = flag.flag_variations.select { |variation| variation.archived_at.nil? }.last.key
      ConfigWriter.initialize_config!(config, actor: actor,
        snapshot: Snapshots.initial(flag: flag, off_variation: resting, default_variation: resting))
      config
    end

    private

    def check_definitions!(definitions)
      problems = []
      problems << "Add between 2 and #{FlagVariation::MAX_PER_FLAG} variations." unless definitions.size.between?(2, FlagVariation::MAX_PER_FLAG)
      problems << "Each variation needs its own key." if definitions.pluck(:key).uniq.size != definitions.size
      raise DomainError::Invalid, problems if problems.any?
    end
  end
end
