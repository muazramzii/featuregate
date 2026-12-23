source "https://rubygems.org"

ruby ">= 3.4.0", "< 3.5"

# Framework
gem "rails", "~> 8.1.4"
gem "pg", "~> 1.7"
gem "puma", "~> 8.2"
gem "propshaft", "~> 1.3"
gem "importmap-rails", "~> 2.2"
gem "turbo-rails", "~> 2.0"
gem "stimulus-rails", "~> 1.3"
gem "tailwindcss-rails", "~> 4.7"
gem "bootsnap", ">= 1.18", require: false

# Identity and authorization
gem "devise", "~> 5.0"
gem "pundit", "~> 2.5"

# Database-backed background jobs, cache and Action Cable
gem "solid_queue", "~> 1.7"
gem "solid_cache", "~> 1.0"
gem "solid_cable", "~> 4.1"

# Request throttling
gem "rack-attack", "~> 6.8"

group :development, :test do
  gem "debug", platforms: %i[mri windows], require: "debug/prelude"
  gem "rspec-rails", "~> 8.1"
  gem "factory_bot_rails", "~> 6.5"
  gem "parallel_tests", "~> 5.9"
  gem "brakeman", "~> 8.1", require: false
  gem "bundler-audit", "~> 0.9", require: false
  gem "rubocop-rails-omakase", "~> 1.1", require: false
end

group :development do
  gem "web-console"
end

group :test do
  gem "capybara", "~> 3.40"
  gem "cuprite", "~> 1.0"
  gem "json_schemer", "~> 2.4"
  gem "simplecov", "~> 1.3", require: false
end
