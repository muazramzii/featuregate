# Compares a flag with the same flag in another environment, and copies the
# chosen differences here. "Here" is the environment in the URL, as everywhere.
class FlagCopiesController < ProjectController
  include OpenWork

  before_action :load_comparison

  def show
    authorize @flag
    @picks = @copy.suggested
  end

  def create
    authorize @config, :change?
    @picks = params.permit(copy: []).fetch(:copy, [])
    @reason = params[:reason].to_s
    result = @copy.call(membership: current_membership, picks: @picks, reason: @reason,
      source_version_id: params[:source_version_id].to_s.to_i, base_version_id: params[:base_version_id].to_s.to_i)
    if result.is_a?(ChangeRequest)
      redirect_to change_request_path(result), notice: "Submitted for review. Someone else has to approve it."
    else
      redirect_to flag_path(key: @flag.key), notice: "Copied from #{@source.environment.name}. Version #{result.version_number} is live in #{current_environment.name}."
    end
  rescue DomainError::StaleVersion
    load_comparison
    show_problems [ "This flag changed while the page was open. Below are the differences as they are now. Check them and try again." ], :conflict
  rescue DomainError::Invalid => error
    show_problems error.messages
  rescue DomainError::InvalidState => error
    show_problems [ error.message ]
  rescue ActiveRecord::RecordInvalid => error
    show_problems error.record.errors.full_messages
  end

  private

  def load_comparison
    @flag = current_project.feature_flags.includes(:flag_variations).find_by!(key: params[:flag_key])
    configs = @flag.configs_in_order
    here = configs.index { |config| config.environment_id == current_environment.id }
    @config = configs[here]
    @sources = configs - [ @config ]
    raise ActiveRecord::RecordNotFound if @sources.empty?

    # Without a choice, compare with the environment a change comes from.
    @source = @sources.find { |config| config.environment.key == params[:from] } || @sources[[ here - 1, 0 ].max]
    @copy = Flags::EnvironmentCopy.new(source: @source, target: @config)
    load_open_work
  end

  def show_problems(problems, status = :unprocessable_content)
    @problems = problems
    render :show, status: status
  end
end
