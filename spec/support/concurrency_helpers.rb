# Real threads on real connections. Transactional fixtures would hide locking,
# so these specs commit and then empty the tables they touched.
module ConcurrencyHelpers
  # Runs the block once per item at the same moment. Returns each result, or
  # the exception it raised.
  def race(items)
    ready = Queue.new
    go = Queue.new
    threads = items.map do |item|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          ready << true
          go.pop
          yield item
        rescue StandardError => error
          error
        end
      end
    end
    items.size.times { ready.pop }
    items.size.times { go << true }
    threads.map { |thread| thread.join(20)&.value or raise "deadlock: a thread did not finish" }
  end
end

RSpec.configure do |config|
  config.include ConcurrencyHelpers, :concurrent
  config.after(:each, :concurrent) do
    tables = ActiveRecord::Base.connection.tables - %w[schema_migrations ar_internal_metadata]
    ActiveRecord::Base.connection.execute("TRUNCATE #{tables.map { |table| %("#{table}") }.join(', ')} RESTART IDENTITY CASCADE")
  end
end
