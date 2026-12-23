require "rails_helper"

RSpec.describe ApplicationRecord do
  self.use_transactional_tests = false

  it "relaxes durability for one counter transaction and no further" do
    setting = -> { described_class.connection.select_value("SHOW synchronous_commit") }
    described_class.connection.execute("SET synchronous_commit TO on")
    expect(described_class.quick_transaction { setting.call }).to eq("off")
    expect(setting.call).to eq("on")
  ensure
    described_class.connection.execute("RESET synchronous_commit")
  end

  it "keeps rate limit counters in the shared cache" do
    store = Rack::Attack::Counters.new(SolidCache::Store.new)
    expect([ store.increment("spec-counter", 1, expires_in: 5), store.increment("spec-counter", 1, expires_in: 5) ]).to eq([ 1, 2 ])
  ensure
    store.delete("spec-counter")
  end
end
