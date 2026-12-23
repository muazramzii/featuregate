require "digest"
require "json"

module FeatureGate
  # Remembers recent answers for a limited time and in limited number. Contexts
  # are kept only as a digest.
  class LastKnown
    MAX_ENTRIES = 1_000

    def initialize(ttl:)
      @ttl = ttl
      @entries = {}
      @lock = Mutex.new
    end

    def store(key, context, result)
      id = id_for(key, context)
      @lock.synchronize do
        @entries.delete(id)
        next if result.source != :api

        @entries.shift if @entries.size >= MAX_ENTRIES
        @entries[id] = [ result, now + @ttl ]
      end
    end

    def fetch(key, context)
      id = id_for(key, context)
      @lock.synchronize do
        result, expires_at = @entries[id]
        next result if expires_at && now < expires_at

        @entries.delete(id)
        nil
      end
    end

    private

    def id_for(key, context)
      Digest::SHA256.digest(JSON.generate([ key.to_s, context.map { |name, value| [ name.to_s, value ] }.sort_by(&:first) ]))
    end

    def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end
end
