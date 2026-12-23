class ChangeRequestsController < ReleaseRecordController
  before_action :load_request

  def show
    authorize @request
    @base = @request.base_version
    @diff = Snapshots::Diff.new(@base.snapshot, @request.proposed_snapshot)
    @events = current_organization.audit_events.where(resource_type: "ChangeRequest", resource_id: @request.id).includes(:actor).order(:created_at, :id)
  end

  def submit
    authorize @request
    workflow.submit!
    done "Submitted for review. Someone else has to approve it."
  end

  def approve
    authorize @request, :review?
    workflow.approve!(note: params[:note].to_s)
    done "Approved. Nothing has changed yet: apply it when you are ready."
  end

  def reject
    authorize @request, :review?
    workflow.reject!(note: params[:note].to_s)
    done "Rejected. #{@request.requester.name} can see your note."
  end

  def cancel
    authorize @request
    workflow.cancel!
    done "Request cancelled."
  end

  def apply
    authorize @request
    workflow.apply!
    done "Applied. #{@request.feature_flag.key} is now on version #{@request.applied_version.version_number} in #{current_environment.name}."
  end

  # Lets a reviewer try the proposed configuration before approving it.
  def preview
    authorize @request.flag_config
    result = Evaluation::Preview.call(snapshot: @request.proposed_snapshot, config: @request.flag_config, json: params[:context])
    render partial: "flags/preview_result", locals: { result: result }, status: result.ok? ? :ok : :unprocessable_content
  end

  private

  def load_request
    @request = find_in_environment(ChangeRequest)
  end

  def workflow = Releases::ChangeRequestWorkflow.new(@request, current_membership)

  def done(message) = redirect_to(change_request_path(@request), notice: message)
end
