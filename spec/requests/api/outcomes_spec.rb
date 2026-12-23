require "rails_helper"

RSpec.describe "Reporting results over the API" do
  let(:workspace) { TestWorkspace.new }
  let(:flag) { workspace.flag }
  let(:config) { workspace.config(flag, :production) }
  let(:token) { workspace.api_key.last }

  def outcome(**changes) = { flag_key: flag.key, variation_key: "on", ok: 9, errors: 1 }.merge(changes)

  def send_report(outcomes, id: SecureRandom.uuid) = api_post("outcomes", { report_id: id, outcomes: outcomes }, token: token)

  it "adds the totals of a minute together" do
    travel_to Time.utc(2026, 6, 1, 12, 0, 10)
    send_report([ outcome, outcome(ok: 1, errors: 0), outcome(variation_key: "off", ok: 5, errors: 0) ])
    expect(response).to have_http_status(:accepted)
    expect(json).to eq("accepted" => 3, "rejected" => 0, "duplicate" => false)
    send_report([ outcome ])
    expect(config.outcome_buckets.order(:variant_key).pluck(:bucket_start, :variant_key, :ok_count, :error_count))
      .to eq([ [ Time.utc(2026, 6, 1, 12), "off", 5, 0 ], [ Time.utc(2026, 6, 1, 12), "on", 19, 2 ] ])
  end

  it "counts a repeated report once, but the same id in another environment again" do
    2.times { send_report([ outcome ], id: "report-0001") }
    expect(json).to eq("accepted" => 0, "rejected" => 0, "duplicate" => true)
    api_post "outcomes", { report_id: "report-0001", outcomes: [ outcome ] }, token: workspace.api_key("staging").last
    expect(json["accepted"]).to eq(1)
    expect(OutcomeBucket.pluck(:ok_count)).to eq([ 9, 9 ])
  end

  it "rejects entries it can't use and counts the rest" do
    other = TestWorkspace.new
    other.flag(key: "elsewhere")
    broken = [ outcome(flag_key: "ghost"), outcome(flag_key: "elsewhere"), outcome(variation_key: "maybe"), outcome(ok: -1), outcome(ok: 1.5), outcome(ok: "9"), outcome(errors: nil),
      outcome(ok: 0, errors: 0), outcome(ok: 1_000_001), outcome(flag_key: nil), "text", [] ]
    send_report([ *broken, outcome ])
    expect(json).to eq("accepted" => 1, "rejected" => broken.size, "duplicate" => false)
    expect(OutcomeBucket.sole).to have_attributes(ok_count: 9, error_count: 1)
  end

  it "refuses bodies of the wrong shape" do
    [ { outcomes: [ outcome ] }, { report_id: "short", outcomes: [ outcome ] }, { report_id: "has spaces in it", outcomes: [ outcome ] }, { report_id: 12_345_678, outcomes: [ outcome ] },
      { report_id: "report-0001" }, { report_id: "report-0001", outcomes: [] }, { report_id: "report-0001", outcomes: {} }, { report_id: "report-0001", outcomes: [ outcome ] * 501 } ].each do |body|
      api_post "outcomes", body, token: token
      expect(response).to have_http_status(:unprocessable_content), "accepted #{body.inspect.first(80)}"
    end
    expect(OutcomeBucket.count).to eq(0)
  end

  it "can stop a rollout from end to end" do
    workspace.configure(config, enabled: true)
    plan = rollout_with_brake(config, [ 50 ], [ 100 ], action: "revert")
    travel 2.minutes
    send_report([ outcome(ok: 80, errors: 40), outcome(variation_key: "off", ok: 119, errors: 1) ])
    perform_enqueued_jobs(only: [ RolloutScheduleJob, CheckRolloutBrakeJob ]) { RolloutScheduleJob.perform_later }
    expect(plan.reload).to be_reverted
    api_post "evaluate", { flag_key: flag.key, context: { targeting_key: "customer-1" }, default: false }, token: token
    expect(json).to include("value" => false, "reason" => "DEFAULT")
  end
end
