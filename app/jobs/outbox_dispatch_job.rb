# Enqueued after each commit and swept every minute, so an event survives a
# worker that dies between the commit and the enqueue.
class OutboxDispatchJob < ApplicationJob
  queue_as :critical

  def perform
    delivered = Outbox.drain
    self.class.perform_later if delivered == Outbox::BATCH
  end
end
