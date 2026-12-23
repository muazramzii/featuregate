class ApiKeysController < ProjectController
  EXPIRY = { "" => "Never", "30" => "In 30 days", "90" => "In 90 days", "365" => "In 1 year" }.freeze
  GRACE = { "0" => "Stop working now", "1" => "Keep working for 1 hour", "24" => "Keep working for 24 hours", "168" => "Keep working for 7 days" }.freeze

  before_action :load_key, only: %i[rotate revoke]

  def index
    authorize current_environment
    @page = Page.new(current_environment.api_keys.includes(:created_by, :rotated_from).order(id: :desc), number: page_number)
  end

  def new
    @key = current_environment.api_keys.new(scopes: ApiKey::SCOPES)
    authorize @key, :create?
  end

  # Answers with the page itself instead of a redirect: the secret exists only
  # in this response and is never stored, not even in the session.
  def create
    input = params.expect(api_key: [ :name, :expires_in, scopes: [] ])
    @key = current_environment.api_keys.new(name: input[:name], scopes: Array(input[:scopes]).reject(&:blank?))
    authorize @key
    raise DomainError::Invalid, "Choose one of the listed expiry times." unless EXPIRY.key?(input[:expires_in].to_s)

    @key, @token = Workspaces::ApiKeys.new(current_membership).issue!(environment: current_environment, name: @key.name, scopes: @key.scopes,
      expires_at: input[:expires_in].presence&.to_i&.days&.from_now)
    render :secret, status: :created
  rescue ActiveRecord::RecordInvalid => error
    @key = error.record
    @problems = error.record.errors.full_messages
    render :new, status: :unprocessable_content
  end

  def rotate
    authorize @key, :update?
    raise DomainError::Invalid, "Choose one of the listed options for the old key." unless GRACE.key?(params[:grace].to_s)

    @old_key = @key
    @key, @token = Workspaces::ApiKeys.new(current_membership).rotate!(@old_key, grace: params[:grace].to_s.to_i.hours)
    render :secret, status: :created
  end

  def revoke
    authorize @key, :destroy?
    Workspaces::ApiKeys.new(current_membership).revoke!(@key)
    redirect_to api_keys_path, notice: "#{@key.name} revoked. Requests that use it now get 401."
  end

  private

  def load_key
    @key = current_environment.api_keys.find(params[:id])
  end
end
