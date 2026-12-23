require_relative "lib/featuregate/version"

Gem::Specification.new do |spec|
  spec.name = "featuregate-sdk"
  spec.version = FeatureGate::SDK_VERSION
  spec.authors = [ "FeatureGate" ]
  spec.summary = "Server-side Ruby client for the FeatureGate evaluation API"
  spec.required_ruby_version = ">= 3.2"
  spec.files = Dir["lib/**/*.rb", "README.md"]
  spec.metadata = { "rubygems_mfa_required" => "true", "allowed_push_host" => "none" }
end
