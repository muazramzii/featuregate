class FlagsController < ProjectController
  before_action :load_flag, except: %i[index new create]

  def index
    authorize current_environment
    @filter = Flags::Filter.new(params, environment: current_environment, stale_after_days: current_organization.stale_after_days)
    scope = @filter.apply(current_project.feature_flags).includes(:owner, flag_configs: %i[environment current_version]).order(:key)
    @page = Page.new(scope, number: page_number)
    @tags = current_project.feature_flags.live.pluck(Arel.sql("DISTINCT unnest(tags)")).sort
    @total = current_project.feature_flags.count
  end

  def new
    @flag = current_project.feature_flags.new(value_type: "boolean", lifecycle: "active", owner: current_user)
    authorize @flag, :create?
    @variations = blank_variations
  end

  def create
    @flag = current_project.feature_flags.new(flag_params.except(:tag_list).merge(params.expect(flag: %i[key value_type])))
    authorize @flag
    @flag.tags = tag_list
    @variations = variation_rows
    definitions = @flag.boolean? ? [] : @variations.reject { |row| row.values.all?(&:blank?) }.map { |row| parse_variation(row, @flag.value_type) }
    flag = Flags::Create.call(project: current_project, membership: current_membership, variations: definitions,
      attributes: @flag.attributes.slice("key", "name", "description", "value_type", "lifecycle", "owner_id", "tags"))
    redirect_to flag_path(key: flag.key), notice: "Flag created. It is switched off in every environment."
  rescue ActiveRecord::RecordInvalid => error
    show_problems(:new, error.record.is_a?(FeatureFlag) ? error.record.errors.full_messages : error.record.errors.full_messages.map { |message| "Variation \"#{error.record.key}\": #{message}" })
  rescue DomainError::Invalid => error
    show_problems(:new, error.messages)
  end

  def show
    authorize @flag
    load_open_work
    @versions = @config.flag_versions.includes(:created_by).order(version_number: :desc).limit(5)
    @summary = Analytics::Summary.new(current_environment, range: Analytics::Range.find("24h"), config: @config)
    @configs = @flag.flag_configs.includes(:environment, :current_version).sort_by { |config| Environment::KINDS.index(config.environment.kind) }
  end

  def edit
    authorize @flag, :update?
  end

  def update
    authorize @flag
    Flags::Lifecycle.new(@flag, current_membership).update!(flag_params.except(:tag_list).merge(tags: tag_list))
    redirect_to flag_path(key: @flag.key), notice: "Flag details saved."
  rescue ActiveRecord::RecordInvalid
    show_problems(:edit, @flag.errors.full_messages)
  end

  def targeting
    authorize @flag, :show?
    load_open_work
    @snapshot = @config.snapshot
    @base_version_id = @config.current_version_id
    @segments = segment_choices(@snapshot)
  end

  # Saves directly outside production and proposes a change request inside it.
  # On a problem the form comes back with everything that was typed.
  def update_targeting
    authorize @config, :change?
    form = Flags::TargetingForm.new(targeting_params, flag: @flag)
    @base_version_id = params[:base_version_id].to_s.to_i
    @reason = params[:reason].to_s

    if current_environment.production?
      request = Releases::ChangeRequestWorkflow.propose!(config: @config, membership: current_membership, base_version_id: @base_version_id,
        reason: @reason, submit: params[:intent] != "draft") { |snapshot| form.apply_to(snapshot) }
      redirect_to change_request_path(request), notice: request.draft? ? "Draft saved. Nobody else is asked to review it until you submit it." : "Submitted for review. Someone else has to approve it."
    else
      version = Flags::ConfigWriter.new(@config).commit(expected_version_id: @base_version_id, kind: "edit", actor: current_user,
        reason: @reason) { |snapshot| form.apply_to(snapshot) }
      redirect_to targeting_flag_path(key: @flag.key), notice: "Saved as version #{version.version_number}. It is live in #{current_environment.name}."
    end
  rescue DomainError::StaleVersion => error
    keep_typed(form, [ error.message, "Your edits are still below. Copy what you need, then reload to start from the current version." ], :conflict)
  rescue DomainError::Invalid, DomainError::InvalidState => error
    keep_typed(form, error.is_a?(DomainError::Invalid) ? error.messages : [ error.message ], :unprocessable_content)
  rescue ActiveRecord::RecordInvalid => error
    keep_typed(form, error.record.errors.full_messages, :unprocessable_content)
  end

  # Tests the edits on screen, or the saved configuration when none are sent.
  def preview
    authorize @config
    snapshot = @config.snapshot
    if params[:targeting].present?
      snapshot = Flags::TargetingForm.new(targeting_params, flag: @flag).apply_to(snapshot)
      Snapshots::Validator.validate!(snapshot, flag: @flag)
    end
    render_preview(Evaluation::Preview.call(snapshot: snapshot, config: @config, json: params[:context]))
  rescue DomainError::Invalid => error
    render_preview(Evaluation::Preview::Result.new(error: error.message))
  end

  def toggle
    authorize @config, :change?
    enabled = params[:enabled] == "true"
    base_version_id = params[:base_version_id].to_s.to_i
    if current_environment.production?
      request = Releases::ChangeRequestWorkflow.propose!(config: @config, membership: current_membership, base_version_id: base_version_id,
        reason: params[:reason].to_s) { |snapshot| snapshot.merge("enabled" => enabled) }
      redirect_to change_request_path(request), notice: "Submitted for review. Someone else has to approve it."
    else
      Flags::ConfigWriter.new(@config).commit(expected_version_id: base_version_id, kind: "edit", actor: current_user,
        reason: params[:reason].to_s.presence || "Turned #{enabled ? 'on' : 'off'}") { |snapshot| snapshot.merge("enabled" => enabled) }
      redirect_to flag_path(key: @flag.key), notice: "#{@flag.key} is now #{enabled ? 'on' : 'off'} in #{current_environment.name}."
    end
  rescue ActiveRecord::RecordInvalid => error
    redirect_to flag_path(key: @flag.key), alert: error.record.errors.full_messages.to_sentence
  end

  def kill
    authorize @config, :kill?
    version = Flags::KillSwitch.call(config: @config, membership: current_membership, reason: params[:reason].to_s)
    redirect_to flag_path(key: @flag.key), notice: "#{@flag.key} is off in #{current_environment.name} as of version #{version.version_number}. Any open request or rollout was closed."
  end

  def variations
    authorize @flag, :show?
    @served = served_in
  end

  def add_variation
    authorize @flag, :update?
    row = params.expect(variation: %i[key name value]).to_h.symbolize_keys
    Flags::Lifecycle.new(@flag, current_membership).add_variation!(**parse_variation(row, @flag.value_type))
    redirect_to variations_flag_path(key: @flag.key), notice: "Variation added. Choose where to serve it in Targeting."
  rescue ActiveRecord::RecordInvalid => error
    redirect_to variations_flag_path(key: @flag.key), alert: error.record.errors.full_messages.to_sentence
  end

  def remove_variation
    authorize @flag, :update?
    variation = @flag.flag_variations.available.find_by!(key: params[:variation_key])
    Flags::Lifecycle.new(@flag, current_membership).remove_variation!(variation)
    redirect_to variations_flag_path(key: @flag.key), notice: "Variation \"#{variation.key}\" removed.", status: :see_other
  end

  def history
    authorize @flag, :show?
    @page = Page.new(@config.flag_versions.includes(:created_by).order(version_number: :desc), number: page_number)
  end

  def version
    authorize @flag, :show?
    @version = @config.flag_versions.find_by!(version_number: params[:number].to_s.to_i)
    @previous = @config.flag_versions.find_by(version_number: @version.version_number - 1)
  end

  def rollback
    authorize @config, :change?
    target = @config.flag_versions.find_by!(version_number: params[:number].to_s.to_i)
    result = Flags::Rollback.call(config: @config, membership: current_membership, target: target,
      base_version_id: params[:base_version_id].to_s.to_i, reason: params[:reason].to_s)
    if result.is_a?(ChangeRequest)
      redirect_to change_request_path(result), notice: "Rollback submitted for review."
    else
      redirect_to history_flag_path(key: @flag.key), notice: "Version #{result.version_number} now serves the configuration from version #{target.version_number}."
    end
  rescue ActiveRecord::RecordInvalid => error
    redirect_to history_flag_path(key: @flag.key), alert: error.record.errors.full_messages.to_sentence
  end

  def analytics
    authorize @flag, :show?
    @range = Analytics::Range.find(params[:range])
    @summary = Analytics::Summary.new(current_environment, range: @range, config: @config)
    @versions = @config.flag_versions.where(created_at: @range.starts_at..).order(:version_number)
  end

  def archive
    authorize @flag
    Flags::Lifecycle.new(@flag, current_membership).archive!(confirmation: params[:confirmation].to_s)
    redirect_to flags_path, notice: "#{@flag.key} archived. Callers now get its off value."
  end

  def restore
    authorize @flag, :archive?
    Flags::Lifecycle.new(@flag, current_membership).restore!
    redirect_to flag_path(key: @flag.key), notice: "#{@flag.key} restored."
  end

  private

  def load_flag
    @flag = current_project.feature_flags.includes(:flag_variations, :owner).find_by!(key: params[:key])
    @config = @flag.config_for(current_environment)
  end

  def load_open_work
    @open_requests = @config.change_requests.open.includes(:requester).order(id: :desc).to_a
    @open_plan = @config.rollout_plans.open.includes(:rollout_steps, :created_by).first
  end

  def flag_params = params.expect(flag: %i[name description lifecycle owner_id tag_list])

  def tag_list = params.dig(:flag, :tag_list).to_s.split(",")

  # Row ids come from the browser, so the nested structure is read as plain
  # data and only known fields are used further down.
  def targeting_params
    permitted = params.fetch(:targeting, ActionController::Parameters.new).permit(:enabled, :off_variation, :default_variation, :default_mode, :reshuffle,
      default_weights: {}, rules: {})
    permitted.to_h
  end

  def keep_typed(form, problems, status)
    load_open_work
    @snapshot = form.merge_into(@config.snapshot)
    @segments = segment_choices(@snapshot)
    show_problems(:targeting, problems, status: status)
  end

  def show_problems(template, problems, status: :unprocessable_content)
    @problems = problems
    render template, status: status
  end

  # The latest version of each active segment, plus whatever is already pinned.
  def segment_choices(snapshot)
    latest = current_project.segments.active.includes(:segment_versions).order(:key).map(&:latest_version)
    pinned = SegmentVersion.joins(:segment).includes(:segment).where(segments: { project_id: current_project.id },
      id: Snapshots.segment_pins(snapshot).pluck("segment_version_id"))
    (latest + pinned.to_a).uniq.sort_by { |version| [ version.segment.key, -version.version_number ] }
  end

  def served_in
    configs = @flag.flag_configs.includes(:environment, :current_version)
    configs.each_with_object(Hash.new { |hash, key| hash[key] = [] }) do |config, served|
      Flags::Lifecycle.served_keys(config.snapshot).each { |key| served[key] << config.environment.name }
    end
  end

  def render_preview(result)
    render partial: "flags/preview_result", locals: { result: result }, status: result.ok? ? :ok : :unprocessable_content
  end

  def blank_variations = Array.new(2) { { key: "", name: "", value: "" } }

  def variation_rows
    rows = params[:variations].respond_to?(:values) ? params[:variations].values : []
    rows = rows.first(FlagVariation::MAX_PER_FLAG).map { |row| row.permit(:key, :name, :value).to_h.symbolize_keys }
    rows.presence || blank_variations
  end

  def parse_variation(row, value_type)
    raise DomainError::Invalid, "Choose a value type." if FeatureFlag::VALUE_TYPES.exclude?(value_type)

    { key: row[:key].to_s.strip, name: row[:name].to_s.strip, value: Snapshots::TypedValue.parse(row[:value], value_type) }
  rescue DomainError::Invalid => error
    raise DomainError::Invalid, "Variation \"#{row[:key]}\": #{error.message.downcase_first}"
  end
end
