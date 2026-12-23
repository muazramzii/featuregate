class AnalyticsController < ProjectController
  def show
    authorize current_environment
    @range = Analytics::Range.find(params[:range])
    @summary = Analytics::Summary.new(current_environment, range: @range)
  end
end
