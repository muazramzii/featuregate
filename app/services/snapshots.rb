module Snapshots
  module_function

  # The starting configuration for a new flag in one environment: switched off.
  def initial(flag:, off_variation:, default_variation:)
    {
      "schema" => Validator::SCHEMA,
      "enabled" => false,
      "value_type" => flag.value_type,
      "variations" => flag.flag_variations.map(&:to_snapshot),
      "off_variation" => off_variation,
      "default_variation" => default_variation,
      "default_weights" => nil,
      "salt" => new_salt,
      "rules" => []
    }
  end

  def new_salt = SecureRandom.hex(16)

  def segment_pins(snapshot)
    Array(snapshot["rules"]).flat_map do |rule|
      conditions = rule.is_a?(Hash) ? Array(rule["conditions"]) : []
      conditions.select { |condition| condition.is_a?(Hash) && condition["type"] == "segment" }
    end
  end

  # segment_version_id => conditions. Versions never change, so evaluating an
  # old snapshot always sees the membership rules it was approved with.
  def pinned_segments(snapshots)
    ids = Array.wrap(snapshots).flat_map { |snapshot| segment_pins(snapshot).map { |pin| pin["segment_version_id"] } }.uniq
    ids.empty? ? {} : SegmentVersion.where(id: ids).pluck(:id, :conditions).to_h
  end
end
