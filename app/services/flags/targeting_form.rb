module Flags
  # Turns the targeting form into a snapshot change. Only known fields are read;
  # anything unparseable is reported by name instead of being guessed at.
  class TargetingForm
    BOOLEAN = { "true" => true, "false" => false }.freeze

    def initialize(params, flag:)
      @params = params
      @flag = flag
      @errors = []
    end

    # Raises when any field could not be understood.
    def apply_to(snapshot)
      updated = merge_into(snapshot)
      raise DomainError::Invalid, @errors if @errors.any?

      updated
    end

    # Best-effort version used to show the form again with what was typed.
    def merge_into(snapshot)
      @errors.clear
      updated = snapshot.merge(
        "variations" => variations_for(snapshot),
        "enabled" => BOOLEAN.fetch(@params[:enabled].to_s, snapshot["enabled"]),
        "off_variation" => @params[:off_variation].to_s,
        "default_variation" => @params[:default_variation].to_s,
        "default_weights" => default_weights,
        "rules" => rules
      )
      updated["salt"] = Snapshots.new_salt if @params[:reshuffle] == "1"
      updated
    end

    private

    # Current variations plus any archived ones this configuration still serves.
    def variations_for(snapshot)
      in_use = snapshot["variations"].pluck("key")
      @flag.flag_variations.select { |variation| variation.archived_at.nil? || in_use.include?(variation.key) }.map(&:to_snapshot)
    end

    def default_weights
      weights(@params[:default_weights], "Default rollout") if @params[:default_mode] == "rollout"
    end

    def rules
      entries(@params[:rules]).map.with_index(1) do |rule, number|
        {
          "id" => rule[:id].presence&.first(40) || "r#{SecureRandom.hex(4)}",
          "name" => rule[:name].to_s.strip,
          "conditions" => ConditionParams.new(rule[:conditions], project: @flag.project, label: "Rule #{number}", errors: @errors).to_a,
          "serve" => serve(rule, number)
        }
      end
    end

    def serve(rule, number)
      return { "weights" => weights(rule[:weights], "Rule #{number}") } if rule[:serve] == "rollout"

      { "variation" => rule[:serve].to_s }
    end

    def weights(input, label)
      pairs = input.respond_to?(:to_h) ? input.to_h : {}
      pairs.to_h do |key, percent|
        points = Snapshots::Weights.basis_points(percent.presence || "0")
        @errors << "#{label}: \"#{percent}\" is not a percentage between 0 and 100 with at most two decimals." if points.nil?
        [ key.to_s, points || 0 ]
      end
    end

    def entries(collection) = ConditionParams.entries(collection)
  end
end
