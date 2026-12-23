# Writes audit events inside the caller's transaction, so an action and its
# record either both commit or both roll back.
module Audit
  REDACTED = "[redacted]".freeze
  SENSITIVE = /secret|token|digest|password|pepper/i

  module_function

  def record!(organization:, action:, resource:, actor: nil, before: {}, after: {}, reason: "", project: nil, environment: nil, label: nil)
    AuditEvent.create!(
      organization: organization, actor: actor, actor_type: actor ? "user" : "system", action: action,
      resource_type: resource.class.name, resource_id: resource.id, resource_label: (label || label_for(resource)).to_s.truncate(255),
      project_id: project&.id, environment_id: environment&.id, request_id: Current.request_id&.first(64), reason: reason.to_s,
      before: redact(before), after: redact(after)
    )
  end

  def label_for(resource)
    %i[key name slug].each { |name| return resource.public_send(name) if resource.respond_to?(name) }
    "#{resource.class.model_name.human} #{resource.id}"
  end

  def redact(value)
    case value
    when Hash then value.to_h { |key, item| [ key.to_s, key.to_s.match?(SENSITIVE) ? REDACTED : redact(item) ] }
    when Array then value.map { |item| redact(item) }
    else value
    end
  end
end
