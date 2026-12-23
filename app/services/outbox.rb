# Transactional outbox. Rows are written with the change they describe; a
# worker delivers them after commit and retries with backoff until they succeed.
module Outbox
  BACKOFF_BASE = 5.seconds
  BATCH = 100

  module_function

  def publish!(event_type:, aggregate_id:, dedupe_key:, payload: {})
    OutboxEvent.create!(event_type: event_type, aggregate_id: aggregate_id, dedupe_key: dedupe_key, payload: payload)
    ActiveRecord.after_all_transactions_commit { OutboxDispatchJob.perform_later }
  end

  # Returns the number of events delivered. SKIP LOCKED lets several workers
  # drain the table without handling the same row twice at the same time.
  def drain(limit: BATCH)
    delivered = 0
    limit.times do
      outcome = deliver_next
      break if outcome == :empty

      delivered += 1 if outcome == :delivered
    end
    delivered
  end

  def deliver_next
    OutboxEvent.transaction do
      event = OutboxEvent.ready.order(:available_at, :id).lock("FOR UPDATE SKIP LOCKED").first
      next :empty if event.nil?

      begin
        OutboxEvent.transaction(requires_new: true) { Outbox::Handlers.call(event) }
        event.update!(processed_at: Time.current, attempts: event.attempts + 1, last_error: nil)
        :delivered
      rescue StandardError => error
        Rails.error.report(error, handled: true, context: { outbox_event_id: event.id })
        attempts = event.attempts + 1
        event.update!(attempts: attempts, available_at: Time.current + (BACKOFF_BASE * (2**attempts)),
          last_error: "#{error.class}: #{error.message}".truncate(500))
        :failed
      end
    end
  end
end
