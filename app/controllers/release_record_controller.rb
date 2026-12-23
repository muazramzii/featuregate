# Shared by change requests and rollout plans. Both live under a project and
# environment, and both are only found through that environment.
class ReleaseRecordController < ProjectController
  private

  def find_in_environment(model)
    model.joins(:flag_config).where(flag_configs: { environment_id: current_environment.id }).readonly(false).find(params[:id])
  end
end
