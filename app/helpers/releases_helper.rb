module ReleasesHelper
  KIND_LABELS = { "initial" => "Created", "edit" => "Edited", "approved_change" => "Approved change", "rollout_step" => "Rollout step",
    "kill_switch" => "Kill switch", "rollback" => "Rollback" }.freeze

  REASONS = {
    "OFF" => "The flag is off, so its off variation is served.",
    "TARGET_MATCH" => "A targeting rule matched.",
    "SEGMENT_MATCH" => "A rule matched through a segment.",
    "ROLLOUT" => "The targeting key fell inside a percentage rollout.",
    "DEFAULT" => "No rule matched, so the default is served.",
    "ERROR" => "The evaluation failed and the caller got its fallback.",
    "FLAG_NOT_FOUND" => "No such flag, so the caller got its fallback."
  }.freeze

  def kind_label(kind) = KIND_LABELS.fetch(kind)

  def reason_text(reason) = REASONS.fetch(reason, reason)

  def release_path(release)
    options = { env_key: release.environment.key }
    release.rollout? ? rollout_plan_path(release.record, **options) : change_request_path(release.record, **options)
  end

  # "change_request.applied" reads as "Change request applied".
  def action_label(action)
    area, verb = action.split(".", 2)
    { "flag_config.kill_switch" => "Kill switch used", "flag_config.edit" => "Configuration edited", "flag_config.approved_change" => "Approved change applied",
      "flag_config.rollout_step" => "Rollout step applied", "flag_config.rollback" => "Configuration rolled back" }
      .fetch(action) { "#{area.humanize} #{verb.to_s.humanize.downcase}" }.sub("Api key", "API key")
  end

  def scheduled_text(step)
    step.scheduled_at ? time_tag_utc(step.scheduled_at) : "When someone runs it"
  end

  # The share of the variation being rolled out in one step.
  def step_percent(step) = Snapshots::Weights.percent(step.weights.values.first)

  def rollout_variation(plan) = plan.rollout_steps.first.weights.keys.first

  def snippet(language, flag)
    fallback = { "boolean" => "false", "string" => "\"control\"", "number" => "0", "json" => "{}" }.fetch(flag.value_type)
    method = { "boolean" => "boolean", "string" => "string", "number" => "number", "json" => "json" }.fetch(flag.value_type)
    case language
    when :ruby
      <<~RUBY
        client = FeatureGate::Client.new(api_key: ENV.fetch("FEATUREGATE_API_KEY"), base_url: "#{request.base_url}")
        client.#{method}("#{flag.key}", default: #{fallback}, context: { targeting_key: user.id.to_s })
      RUBY
    when :typescript
      <<~TS
        const client = new FeatureGateClient({ apiKey: process.env.FEATUREGATE_API_KEY!, baseUrl: "#{request.base_url}" });
        await client.#{method}("#{flag.key}", { targeting_key: user.id }, #{fallback});
      TS
    when :curl
      <<~SH
        curl -X POST #{request.base_url}/api/v1/evaluate \\
          -H "Authorization: Bearer $FEATUREGATE_API_KEY" -H "Content-Type: application/json" \\
          -d '{"flag_key":"#{flag.key}","context":{"targeting_key":"demo-123"},"default":#{fallback}}'
      SH
    end
  end
end
