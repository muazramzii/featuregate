module TargetingHelper
  OPERATOR_KINDS = { "exists" => "exists", "in_segment" => "segment" }
    .merge(Snapshots::ConditionRules::SCALAR_OPERATORS.index_with("scalar"))
    .merge(Snapshots::ConditionRules::LIST_OPERATORS.index_with("list"))
    .merge(Snapshots::ConditionRules::NUMERIC_OPERATORS.index_with("number")).freeze

  def operator_options(selected, segments:)
    operators = Snapshots::ConditionRules::OPERATOR_LABELS.reject { |operator, _| operator == "in_segment" && segments.nil? }
    options_for_select(operators.map { |operator, label| [ label, operator, { data: { kind: OPERATOR_KINDS.fetch(operator) } } ] }, selected)
  end

  def condition_value_type(value)
    case Array.wrap(value).first
    when Numeric then "number"
    when true, false then "boolean"
    else "text"
    end
  end

  def condition_text(value) = Array.wrap(value).join("\n")

  def segment_version_label(version) = "#{version.segment.name} (#{version.segment.key}, v#{version.version_number})"

  def blank_rule(snapshot)
    { "id" => "", "name" => "", "conditions" => [ { "type" => "attribute", "attribute" => "", "operator" => "equals", "value" => "" } ],
      "serve" => { "variation" => snapshot["variations"].first["key"] } }
  end

  def sample_context
    JSON.pretty_generate("targeting_key" => "user-1042", "plan" => "pro", "country" => "MY")
  end
end
