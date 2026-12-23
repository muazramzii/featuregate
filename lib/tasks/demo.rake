namespace :demo do
  desc "Print a new staging key for the demo workspace (development only)"
  task key: :environment do
    abort "Only available outside production." if Rails.env.production?

    environment = Organization.find_by(slug: "meranti-labs")&.projects&.find_by(key: "storefront")&.environments&.find_by(key: ENV.fetch("ENVIRONMENT", "staging"))
    abort "Run bin/rails db:seed first." if environment.nil?

    owner = environment.organization.memberships.owners.first
    _, token = Workspaces::ApiKeys.new(owner).issue!(environment: environment, name: "Local example", scopes: ApiKey::SCOPES, expires_at: 7.days.from_now)
    puts token
  end
end
