class SettingsController < WorkspaceController
  NUMERIC = %w[audit_retention_days metrics_retention_days stale_after_days].freeze

  def show
    authorize current_organization
    @organization = current_organization
    count_purgeable
  end

  def update
    @organization = current_organization
    authorize @organization
    input = params.expect(organization: [ :name, *NUMERIC ])
    before = { "name" => @organization.name }.merge(NUMERIC.index_with { |name| @organization.setting(name) })
    @organization.name = input[:name]
    @organization.settings = @organization.settings.merge(NUMERIC.index_with { |name| Integer(input[name], 10, exception: false) })

    if @organization.valid?
      Organization.transaction do
        @organization.save!
        after = { "name" => @organization.name }.merge(NUMERIC.index_with { |name| @organization.setting(name) })
        changed = after.reject { |key, value| before[key] == value }
        Audit.record!(organization: @organization, actor: current_user, action: "organization.updated", resource: @organization,
          before: before.slice(*changed.keys), after: changed) if changed.any?
      end
      redirect_to settings_path, notice: "Workspace settings saved."
    else
      count_purgeable
      render :show, status: :unprocessable_content
    end
  end

  def purge_audit
    authorize current_organization
    raise DomainError::Invalid, "Type the workspace name to confirm." if params[:confirmation].to_s != current_organization.name

    removed = Retention.purge_audit!(organization: current_organization, membership: current_membership)
    redirect_to settings_path, notice: "#{removed} audit #{'event'.pluralize(removed)} removed. The purge itself was recorded."
  end

  private

  def count_purgeable
    days = @organization.audit_retention_days_was
    @purgeable = @organization.audit_events.where(created_at: ...days.days.ago).count
  end
end
