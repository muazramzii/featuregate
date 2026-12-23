# Read model that lists change requests and rollout plans together.
class Release
  attr_reader :record

  delegate :state, :reason, :created_at, :feature_flag, :environment, to: :record

  class << self
    def awaiting(project, limit:)
      ReleasePage.new(project, awaiting_filters, number: 1).records.first(limit)
    end

    def awaiting_count(project)
      scope = { flag_configs: { project_id: project.id } }
      ChangeRequest.joins(:flag_config).where(scope).where(awaiting_filters[:requests]).count +
        RolloutPlan.joins(:flag_config).where(scope).where(awaiting_filters[:plans]).count
    end

    # Rows of (record_type, record_id, created_at) across both tables.
    def union(project, requests:, plans:)
      parts = [ [ ChangeRequest, requests ], [ RolloutPlan, plans ] ].map do |model, conditions|
        table = model.quoted_table_name
        model.joins(:flag_config).where(flag_configs: { project_id: project.id }).where(conditions)
          .select("'#{model.name}' AS record_type, #{table}.id AS record_id, #{table}.created_at AS created_at").to_sql
      end
      FlagConfig.unscoped.select("releases.*").from("(#{parts.join(' UNION ALL ')}) releases")
        .order(Arel.sql("releases.created_at DESC, releases.record_type, releases.record_id DESC"))
    end

    private

    def awaiting_filters = { requests: { state: "pending" }, plans: { state: "pending_approval" } }
  end

  def initialize(record)
    @record = record
  end

  def rollout? = record.is_a?(RolloutPlan)

  def title
    return "Rollout in #{record.rollout_steps.size} #{'step'.pluralize(record.rollout_steps.size)}" if rollout?

    record.kind == "rollback" ? "Rollback" : "Configuration change"
  end

  def author = rollout? ? record.created_by : record.requester
end
