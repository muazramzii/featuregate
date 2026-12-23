module Snapshots
  # Every difference between two snapshots, phrased for a reviewer.
  class Diff
    Entry = Data.define(:label, :before, :after) do
      def kind
        return :added if before.nil?

        after.nil? ? :removed : :changed
      end
    end

    def initialize(before, after)
      @before = before
      @after = after
    end

    def entries
      @entries ||= [
        entry("Flag", state(@before), state(@after)),
        entry("Default rollout", Describer.default(@before), Describer.default(@after)),
        keyless_entry,
        entry("Variation when off", @before["off_variation"], @after["off_variation"]),
        *variation_entries, *rule_entries, order_entry, salt_entry
      ].compact
    end

    def reshuffles? = @before["salt"] != @after["salt"]

    def empty? = entries.empty?

    private

    def entry(label, before, after)
      Entry.new(label: label, before: before, after: after) unless before == after
    end

    def state(snapshot) = snapshot["enabled"] ? "On" : "Off"

    # Without a percentage split this is the default itself, which is listed above.
    def keyless_entry
      return if @before["default_weights"].nil? && @after["default_weights"].nil?

      entry("Variation without a targeting key", @before["default_variation"], @after["default_variation"])
    end

    def variation_entries
      before = @before["variations"].to_h { |item| [ item["key"], JSON.generate(item["value"]) ] }
      after = @after["variations"].to_h { |item| [ item["key"], JSON.generate(item["value"]) ] }
      (before.keys | after.keys).filter_map { |key| entry("Variation #{key}", before[key], after[key]) }
    end

    def rule_entries
      before = @before["rules"].index_by { |rule| rule["id"] }
      after = @after["rules"].index_by { |rule| rule["id"] }
      (before.keys | after.keys).filter_map do |id|
        label = "Rule \"#{(after[id] || before[id])['name']}\""
        entry(label, before[id] && Describer.rule(before[id], keys: Describer.variation_keys(@before)), after[id] && Describer.rule(after[id], keys: Describer.variation_keys(@after)))
      end
    end

    def order_entry
      shared = @before["rules"].pluck("id") & @after["rules"].pluck("id")
      names = ->(snapshot) { snapshot["rules"].select { |rule| shared.include?(rule["id"]) }.pluck("name").join(", ") }
      ids = ->(snapshot) { snapshot["rules"].pluck("id") & shared }
      entry("Rule order", names.call(@before), names.call(@after)) if ids.call(@before) != ids.call(@after)
    end

    def salt_entry
      Entry.new(label: "Rollout salt", before: "Current assignment", after: "Reshuffled: users will be reassigned") if reshuffles?
    end
  end
end
