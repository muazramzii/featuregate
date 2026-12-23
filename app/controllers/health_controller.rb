class HealthController < ActionController::API
  include Stateless

  # The process is up. Does not touch the database, so a database outage does
  # not make an orchestrator restart healthy web processes.
  def live
    render json: { status: "ok" }
  end

  # The process can serve traffic: the database answers and is fully migrated.
  def ready
    ActiveRecord::Base.connection_pool.with_connection { |connection| connection.select_value("SELECT 1") }
    pending = ActiveRecord::Base.connection_pool.migration_context.needs_migration?
    render json: { status: pending ? "migrations_pending" : "ok" }, status: pending ? :service_unavailable : :ok
  rescue ActiveRecord::ActiveRecordError, PG::Error
    render json: { status: "database_unavailable" }, status: :service_unavailable
  end
end
