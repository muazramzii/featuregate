class RetentionJob < ApplicationJob
  queue_as :default

  def perform = Retention.prune_operational_data
end
