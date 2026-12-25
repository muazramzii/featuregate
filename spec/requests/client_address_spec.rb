require "rails_helper"

RSpec.describe "The address a request is counted under" do
  def counted_address(headers, remote: "100.64.0.3", header: "X-Real-IP")
    seen = nil
    app = ->(env) { seen = Rack::Request.new(env).ip; [ 200, {}, [] ] }
    app = ClientAddress.new(app, header: header) if header
    app.call(Rack::MockRequest.env_for("/sign-in", headers.merge("REMOTE_ADDR" => remote)))
    seen
  end

  it "comes from the platform's header when one is configured" do
    expect(counted_address({ "HTTP_X_REAL_IP" => "203.0.113.7" })).to eq "203.0.113.7"
    expect(counted_address({ "HTTP_X_REAL_IP" => "2001:db8::7" })).to eq "2001:db8::7"
  end

  it "ignores addresses the visitor claims in other headers" do
    claimed = { "HTTP_X_REAL_IP" => "203.0.113.7", "HTTP_X_FORWARDED_FOR" => "198.51.100.1", "HTTP_FORWARDED" => "for=198.51.100.2" }
    expect(counted_address(claimed)).to eq "203.0.113.7"
    expect(counted_address(claimed.merge("HTTP_X_REAL_IP" => "10.0.0.8"))).to eq "10.0.0.8"
  end

  it "stays the connection's address when the header is missing or isn't one address" do
    [ nil, "", "unknown", "203.0.113.0/24", "203.0.113.7, 198.51.100.1" ].each do |value|
      expect(counted_address({ "HTTP_X_REAL_IP" => value }.compact)).to eq "100.64.0.3"
    end
  end

  it "comes from X-Forwarded-For, and never from Forwarded, behind an ordinary proxy" do
    behind_proxy = { "HTTP_X_FORWARDED_FOR" => "203.0.113.7", "HTTP_FORWARDED" => "for=198.51.100.2" }
    expect(counted_address(behind_proxy, remote: "172.18.0.1", header: nil)).to eq "203.0.113.7"
    expect(counted_address({ "HTTP_FORWARDED" => "for=198.51.100.2" }, remote: "172.18.0.1", header: nil)).to eq "172.18.0.1"
  end
end
