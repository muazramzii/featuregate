require "rails_helper"

RSpec.describe ApplicationCable::Connection, type: :channel do
  it "accepts a signed-in user and rejects everybody else" do
    user = create(:user)
    connect "/cable", env: { "warden" => instance_double(Warden::Proxy, user: user) }
    expect(connection.current_user).to eq(user)
    expect { connect "/cable", env: { "warden" => instance_double(Warden::Proxy, user: nil) } }.to have_rejected_connection
  end
end
