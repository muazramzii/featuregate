require "rails_helper"

RSpec.describe "Demo workspace pages for the role release_manager" do
  it_behaves_like "every dashboard page opens", "release_manager"
end
