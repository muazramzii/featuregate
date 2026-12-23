require "rails_helper"

RSpec.describe "Demo workspace pages for the role admin" do
  it_behaves_like "every dashboard page opens", "admin"
end
