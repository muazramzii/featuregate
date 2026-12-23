class OverviewsController < ProjectController
  def show
    authorize current_environment
    flags = current_project.feature_flags.live
    configs = current_environment.flag_configs.joins(:feature_flag).merge(FeatureFlag.live)
    @flag_count = flags.count
    @enabled_count = configs.where(enabled: true).count
    @stale_flags = flags.stale(current_organization.stale_after_days).order(:key).limit(5).to_a
    @stale_count = flags.stale(current_organization.stale_after_days).count
    @pending = Release.awaiting(current_project, limit: 5)
    @pending_count = Release.awaiting_count(current_project)
    @summary = Analytics::Summary.new(current_environment, range: Analytics::Range.find("24h"))
    @recent = FlagVersion.joins(flag_config: :feature_flag).includes(:created_by, flag_config: %i[feature_flag environment])
      .where(flag_configs: { project_id: current_project.id }).where.not(change_kind: "initial").order(created_at: :desc, id: :desc).limit(8)
  end
end
