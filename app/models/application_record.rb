class ApplicationRecord < ActiveRecord::Base
  primary_abstract_class

  # For counters only. The commit returns before it has reached the disk, which
  # keeps the lock on a busy row short. If the database server crashes, the last
  # moment of counts can be missing. The data stays consistent either way.
  def self.quick_transaction
    transaction do
      connection.execute("SET LOCAL synchronous_commit TO off")
      yield
    end
  end
end
