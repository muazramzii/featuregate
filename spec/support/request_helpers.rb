module RequestHelpers
  def json = JSON.parse(response.body)

  # Calls the evaluation API the way a server would: a bearer token and JSON.
  def api_post(path, body = nil, token: nil, raw: nil, headers: {})
    headers = { "CONTENT_TYPE" => "application/json" }.merge(headers)
    headers["HTTP_AUTHORIZATION"] = "Bearer #{token}" if token
    post "/api/v1/#{path}", params: raw || body.to_json, headers: headers
  end

  def workspace_path_for(workspace) = "/w/#{workspace.organization.slug}"

  def environment_path_for(workspace, key) = "#{workspace_path_for(workspace)}/p/#{workspace.project.key}/#{key}"

  # Counters need a real store. Everywhere else the cache is off. Time stands
  # still so that a counting window can't end halfway through.
  def with_rate_limits(&)
    previous = Rack::Attack.cache.store
    Rack::Attack.cache.store = ActiveSupport::Cache::MemoryStore.new
    freeze_time(&)
  ensure
    Rack::Attack.cache.store = previous
  end
end

RSpec.configure { |config| config.include RequestHelpers, type: :request }
