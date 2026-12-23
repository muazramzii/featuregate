class MetricReceipt < ApplicationRecord
  LIFETIME = 24.hours

  belongs_to :environment

  # Returns the ids nobody has claimed before. Sorted, so that two requests with
  # the same ids wait for each other instead of deadlocking.
  def self.claim(environment, ids, now: Time.current)
    return Set.new if ids.empty?

    rows = ids.sort.map { |id| { environment_id: environment.id, event_id: id, expires_at: now + LIFETIME } }
    insert_all(rows, unique_by: %i[environment_id event_id], returning: :event_id).rows.flatten.to_set
  end
end
