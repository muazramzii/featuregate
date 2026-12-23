# Loads the fictional Meranti Labs workspace. It is meant for development, so
# production needs an explicit opt-in and a password of your own.
if Rails.env.production? && ENV["FEATUREGATE_SEED_DEMO"] != "1"
  puts "Skipped demo data. Set FEATUREGATE_SEED_DEMO=1 and DEMO_PASSWORD to load it in production."
else
  require Rails.root.join("db/seeds/demo_workspace")
  DemoWorkspace.new.call
end
