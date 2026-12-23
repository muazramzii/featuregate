module Flags
  # Copies what a flag serves in one environment to another, one difference at a
  # time. The target keeps its own rollout salt, so a copy never moves anyone to
  # the other side of a percentage. Production copies go through review.
  class EnvironmentCopy
    Difference = Data.define(:key, :entries) do
      def rule? = key.start_with?("rule:")

      # A rule that only the target has. Copying the difference removes it.
      def removal? = rule? && entries.any? { |entry| entry.kind == :removed }
    end

    FIELDS = {
      "state" => %w[enabled], "default" => %w[default_variation default_weights], "off" => %w[off_variation]
    }.freeze

    attr_reader :source, :target

    # Both are configurations of the same flag.
    def initialize(source:, target:)
      raise ArgumentError, "copy between two environments of one flag" if source.id == target.id || source.feature_flag_id != target.feature_flag_id

      @source = source
      @target = target
      @from = match_rules(source.snapshot, target.snapshot)
    end

    def differences
      @differences ||= keys.filter_map do |key|
        entries = Snapshots::Diff.new(@target.snapshot, merge(@target.snapshot, [ key ])).entries
        Difference.new(key: key, entries: entries) if entries.any?
      end
    end

    # What to tick for someone who has not decided yet. Left out is whatever could
    # surprise people in the target: turning the flag on or off, removing a rule
    # that exists only there, and overtaking a rollout that is still running.
    def suggested
      skipped = [ "state" ]
      skipped << "default" if @target.open_rollout_plan
      differences.reject(&:removal?).map(&:key) - skipped
    end

    # Returns a change request in production and a new version anywhere else. The
    # two version ids are the ones the member was looking at.
    def call(membership:, picks:, source_version_id:, base_version_id:, reason:)
      raise DomainError::StaleVersion if @source.current_version_id != source_version_id

      picks &= differences.map(&:key)
      raise DomainError::Invalid, "Tick at least one difference to copy." if picks.empty?

      if @target.production?
        Releases::ChangeRequestWorkflow.propose!(config: @target, membership: membership, base_version_id: base_version_id,
          reason: reason, kind: "copy", source_version: @source.current_version) { |snapshot| merge(snapshot, picks) }
      else
        Pundit.authorize(membership, @target, :edit?)
        ConfigWriter.new(@target).commit(expected_version_id: base_version_id, kind: "copy", actor: membership.user,
          reason: note(reason)) { |snapshot| merge(snapshot, picks) }
      end
    end

    private

    def keys
      rules = (@target.snapshot["rules"] + @from["rules"]).pluck("id").uniq
      FIELDS.keys + rules.map { |id| "rule:#{id}" } + [ "order" ]
    end

    def merge(snapshot, picks)
      merged = snapshot.merge(@from.slice(*picks.flat_map { |key| FIELDS.fetch(key, []) }), "rules" => merge_rules(snapshot, picks))
      merged.merge("variations" => variations_for(merged))
    end

    # A picked rule comes from the source and any other from the target. Where that
    # side does not have the rule, it is left out.
    def merge_rules(snapshot, picks)
      ours, theirs = [ snapshot, @from ].map { |side| side["rules"].index_by { |rule| rule["id"] } }
      order = picks.include?("order") ? weave(theirs.keys, ours.keys) : weave(ours.keys, theirs.keys)
      order.filter_map { |id| (picks.include?("rule:#{id}") ? theirs : ours)[id] }
    end

    # Adds the ids that only the second list has, each behind the one it follows there.
    def weave(ids, others)
      others.each_with_index.reduce(ids.dup) do |result, (id, index)|
        next result if result.include?(id)

        result.insert(index.zero? ? 0 : result.index(others[index - 1]) + 1, id)
      end
    end

    # The target may not know a variation that was added to the flag later on.
    def variations_for(snapshot)
      serves = [ { "variation" => snapshot["off_variation"] }, { "variation" => snapshot["default_variation"], "weights" => snapshot["default_weights"] } ] +
        snapshot["rules"].pluck("serve")
      mentioned = serves.flat_map { |serve| [ serve["variation"], *serve["weights"]&.keys ] }.compact
      known = snapshot["variations"].pluck("key")
      return snapshot["variations"] if (mentioned - known).empty?

      @target.feature_flag.flag_variations.select { |variation| (known | mentioned).include?(variation.key) }.map(&:to_snapshot)
    end

    # A rule that was typed in twice has two ids. Going by its name as well shows
    # it as one changed rule instead of one removed and one added.
    def match_rules(from, to)
      ids = from["rules"].pluck("id")
      unmatched = to["rules"].reject { |rule| ids.include?(rule["id"]) }.index_by { |rule| rule["name"] }
      known = to["rules"].pluck("id")
      from.merge("rules" => from["rules"].map do |rule|
        twin = unmatched.delete(rule["name"]) unless known.include?(rule["id"])
        twin ? rule.merge("id" => twin["id"]) : rule
      end)
    end

    def note(reason)
      origin = "Copied from #{@source.environment.name} version #{@source.current_version.version_number}"
      reason.present? ? "#{origin}: #{reason.strip}" : origin
    end
  end
end
