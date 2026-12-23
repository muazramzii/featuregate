class RolloutMailer < ApplicationMailer
  def stopped(plan, user)
    @plan = plan
    @user = user
    @reading = plan.brake_reading
    project = plan.flag_config.project
    @url = rollout_plan_url(org_slug: project.organization.slug, project_key: project.key, env_key: plan.environment.key, id: plan.id)
    mail to: user.email, subject: "The rollout of #{plan.feature_flag.key} in #{plan.environment.name} was stopped"
  end
end
