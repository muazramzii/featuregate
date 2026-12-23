class ReleasesController < ProjectController
  VIEWS = {
    "review" => { label: "Needs a decision", requests: { state: "pending" }, plans: { state: RolloutPlan::WAITING_STATES } },
    "open" => { label: "In progress", requests: { state: %w[draft approved] }, plans: { state: "active" } },
    "closed" => { label: "Closed", requests: { state: ChangeRequest::STATES - ChangeRequest::OPEN_STATES }, plans: { state: RolloutPlan::STATES - RolloutPlan::OPEN_STATES } }
  }.freeze

  def index
    authorize current_project, :show?
    @view = VIEWS.key?(params[:view]) ? params[:view] : "review"
    @page = ReleasePage.new(current_project, VIEWS.fetch(@view).slice(:requests, :plans), number: page_number)
    @review_count = Release.awaiting_count(current_project)
  end
end
