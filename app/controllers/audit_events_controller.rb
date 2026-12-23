class AuditEventsController < WorkspaceController
  def index
    authorize current_organization, :show?
    scope = current_organization.audit_events.newest_first.includes(:actor, :environment)
    scope = scope.where("action LIKE ?", "#{AuditEvent.sanitize_sql_like(params[:area])}.%") if params[:area].present?
    scope = scope.where(actor_id: params[:actor_id]) if params[:actor_id].present?
    scope = scope.where(created_at: day(params[:from])..) if day(params[:from])
    scope = scope.where(created_at: ...(day(params[:to]) + 1.day)) if day(params[:to])
    query = params[:q].to_s.strip
    if query.present?
      scope = scope.where("resource_label ILIKE :q OR reason ILIKE :q", q: "%#{AuditEvent.sanitize_sql_like(query)}%")
    end
    @page = Page.new(scope, number: page_number)
    @areas = current_organization.audit_events.distinct.pluck(Arel.sql("split_part(action, '.', 1)")).sort
    @actors = User.where(id: current_organization.audit_events.select(:actor_id)).order(:name)
  end

  private

  def day(value)
    Date.iso8601(value.to_s).in_time_zone("UTC")
  rescue Date::Error
    nil
  end
end
