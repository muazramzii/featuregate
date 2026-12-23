# Pages through change requests and rollout plans as one list, newest first. The
# union returns ids only; the page's records are then loaded with preloads.
class ReleasePage
  delegate :number, :previous, :next, :multiple?, :any?, to: :@page

  def initialize(project, filters, number:)
    @page = Page.new(Release.union(project, **filters), number: number)
  end

  def records
    @records ||= begin
      rows = @page.records
      found = { "ChangeRequest" => load(ChangeRequest, rows, :requester, { source_version: { flag_config: :environment } }), "RolloutPlan" => load(RolloutPlan, rows, :created_by, :rollout_steps) }
      rows.map { |row| Release.new(found.fetch(row.record_type).fetch(row.record_id)) }
    end
  end

  private

  def load(model, rows, *extra)
    ids = rows.select { |row| row.record_type == model.name }.map(&:record_id)
    model.where(id: ids).includes(*extra, flag_config: %i[feature_flag environment]).index_by(&:id)
  end
end
