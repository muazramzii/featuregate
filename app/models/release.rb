# Read model that lists change requests and rollout plans together.
class Release
  attr_reader :record

  delegate :state, :reason, :created_at, :feature_flag, :environment, to: :record

  def self.awaiting(project)
    collect(project, requests: { state: "pending" }, plans: { state: "pending_approval" })
  end

  def self.collect(project, requests: {}, plans: {}, limit: 100)
    scope = { flag_configs: { project_id: project.id } }
    preload = { flag_config: %i[feature_flag environment] }
    changes = ChangeRequest.joins(:flag_config).where(scope).where(requests).includes(:requester, **preload).order(id: :desc).limit(limit)
    rollouts = RolloutPlan.joins(:flag_config).where(scope).where(plans).includes(:created_by, :rollout_steps, **preload).order(id: :desc).limit(limit)
    (changes.to_a + rollouts.to_a).map { |record| new(record) }.sort_by(&:created_at).reverse.first(limit)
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
