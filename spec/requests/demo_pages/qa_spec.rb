require "rails_helper"

RSpec.describe "Demo workspace pages for the role qa" do
  it_behaves_like "every dashboard page opens", "qa"
end
