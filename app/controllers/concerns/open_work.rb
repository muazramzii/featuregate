# What is still in progress for the configuration on this page. Any change to it
# closes that work, so pages that can change it say so first.
module OpenWork
  private

  def load_open_work
    @open_requests = @config.change_requests.open.includes(:requester).order(id: :desc).to_a
    @open_plan = @config.rollout_plans.open.includes(:rollout_steps, :created_by).first
  end
end
