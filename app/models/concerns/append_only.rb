# History rows are written once. PostgreSQL triggers enforce the same rule for
# statements that bypass Active Record.
module AppendOnly
  extend ActiveSupport::Concern

  def readonly?
    persisted? || super
  end
end
