module Flags
  # Parses condition rows shared by the targeting and segment forms.
  class ConditionParams
    # Rows arrive as { "<row id>" => { ... } } in display order.
    def self.entries(collection)
      return [] unless collection.respond_to?(:values)

      collection.values.grep(Hash)
    end

    def initialize(collection, project:, label:, errors:)
      @rows = self.class.entries(collection)
      @project = project
      @label = label
      @errors = errors
    end

    def to_a = @rows.map { |row| row[:operator] == "in_segment" ? segment(row) : attribute(row) }

    private

    def segment(row)
      version = SegmentVersion.joins(:segment).includes(:segment).find_by(id: row[:segment_version_id], segments: { project_id: @project.id })
      if version.nil?
        @errors << "#{@label}: choose a segment from this project."
        return { "type" => "segment" }
      end

      { "type" => "segment", "operator" => "in_segment", "segment_key" => version.segment.key,
        "segment_version" => version.version_number, "segment_version_id" => version.id }
    end

    def attribute(row)
      { "type" => "attribute", "attribute" => row[:attribute].to_s.strip, "operator" => row[:operator].to_s, "value" => value(row) }
    end

    def value(row)
      text = row[:value].to_s
      case row[:operator]
      when "exists" then { "true" => true, "false" => false }[text.strip.downcase]
      when *Snapshots::ConditionRules::LIST_OPERATORS
        text.split(/[\n,]/).map(&:strip).reject(&:blank?).uniq.map { |item| scalar(item, row[:value_type]) }
      when *Snapshots::ConditionRules::NUMERIC_OPERATORS then Snapshots::TypedValue.parse_number(text)
      else scalar(text.strip, row[:value_type])
      end
    end

    def scalar(text, type)
      converted =
        case type
        when "number" then Snapshots::TypedValue.parse_number(text)
        when "boolean" then { "true" => true, "false" => false }[text.downcase]
        else text
        end
      @errors << "#{@label}: \"#{text.truncate(40)}\" is not a #{type}." if converted.nil?
      converted
    end
  end
end
