require "rails_helper"

RSpec.describe "Demo workspace pages for the role owner" do
  it_behaves_like "every dashboard page opens", "owner"
end
