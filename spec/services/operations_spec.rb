require "rails_helper"

RSpec.describe "Operational services" do
  let!(:workspace) { TestWorkspace.new }
  let!(:flag) { workspace.flag }
  let!(:config) { workspace.config(flag, "production") }
  let(:environment) { workspace.environment("production") }

  describe Outbox do
    before { workspace.configure(config, enabled: true) }

    it "delivers each event once and tells dashboards to refresh" do
      expect(Turbo::StreamsChannel).to receive(:broadcast_refresh_to).with(config).once
      expect(Turbo::StreamsChannel).to receive(:broadcast_refresh_to).with(environment).once
      expect(described_class.drain).to eq(1)
      expect(described_class.drain).to eq(0)
      expect(config.propagation_event).to be_processed
    end

    it "retries with a growing delay and recovers" do
      allow(Turbo::StreamsChannel).to receive(:broadcast_refresh_to).and_raise(IOError, "cable down")
      travel_to(1.second.from_now) do
        expect(described_class.drain).to eq(0)
        expect(OutboxEvent.sole).to have_attributes(attempts: 1, last_error: "IOError: cable down", available_at: 10.seconds.from_now, processed_at: nil)
      end
      allow(Turbo::StreamsChannel).to receive(:broadcast_refresh_to).and_call_original
      expect(described_class.drain).to eq(0)
      travel(15.seconds) { expect(described_class.drain).to eq(1) }
    end

    it "stops retrying after the limit and keeps the row for inspection" do
      OutboxEvent.sole.update!(attempts: OutboxEvent::MAX_ATTEMPTS)
      expect(described_class.drain).to eq(0)
      expect(OutboxEvent.dead.count).to eq(1)
    end

    it "cannot record the same version twice" do
      expect { described_class.publish!(event_type: "flag_config.changed", aggregate_id: config.id, dedupe_key: OutboxEvent.config_key(config.current_version_id)) }
        .to raise_error(ActiveRecord::RecordNotUnique)
    end
  end

  describe Evaluation::Recorder do
    it "adds to hourly counters and stores nothing about the user" do
      service = Evaluation::Service.new(environment)
      requests = [ Evaluation::Service::Request.new(flag_key: flag.key, default: nil), Evaluation::Service::Request.new(flag_key: "ghost", default: "x") ]
      context = Evaluation::Context.parse("targeting_key" => "customer-77", "email" => "person@example.test")
      3.times { described_class.record(service.call(requests, context), latency_ms: 4.0) }
      bucket = EvaluationBucket.sole
      expect(bucket).to have_attributes(count: 3, error_count: 0, variant_key: "off", reason: "OFF", latency_sum_ms: 6.0)
      expect(bucket.attributes.to_json).not_to match(/customer-77|example\.test/)
    end

    it "never lets a metrics failure break an evaluation" do
      allow(EvaluationBucket).to receive(:upsert_all).and_raise(ActiveRecord::StatementInvalid)
      result = Evaluation::Service::Result.new(flag_key: flag.key, value: true, variation_key: "on", reason: "DEFAULT", version: 1, config_id: config.id)
      expect { described_class.record([ result ], latency_ms: 1) }.not_to raise_error
    end
  end

  describe Evaluation::Service do
    it "falls back with ERROR and reports the problem when one flag cannot be evaluated" do
      allow(Evaluation::Evaluator).to receive(:new).and_raise(KeyError)
      result = described_class.new(environment).call([ Evaluation::Service::Request.new(flag_key: flag.key, default: "safe") ], Evaluation::Context.parse({})).sole
      expect(result).to have_attributes(value: "safe", reason: "ERROR", variation_key: nil)
    end
  end

  describe Analytics::Telemetry do
    def event(id, **changes) = { "event_id" => id, "flag_key" => flag.key, "variation_key" => "on", "reason" => "ROLLOUT" }.merge(changes.transform_keys(&:to_s))

    it "counts each event id once per environment" do
      ingest = ->(events, env = environment) { Analytics::Telemetry.new(env).ingest(events).to_h }
      expect(ingest.call([ event("evt-00000001"), event("evt-00000001"), event("evt-00000002") ])).to eq(accepted: 2, duplicates: 1, rejected: 0)
      expect(ingest.call([ event("evt-00000002") ])).to eq(accepted: 0, duplicates: 1, rejected: 0)
      expect(ingest.call([ event("evt-00000002") ], workspace.environment("staging"))).to eq(accepted: 1, duplicates: 0, rejected: 0)
      expect(EvaluationBucket.sum(:count)).to eq(3)
    end

    it "rejects unknown flags, variations, reasons, ids and times" do
      other = TestWorkspace.new.flag(key: "their-flag")
      bad = [ event("evt-00000001", flag_key: other.key), event("evt-00000002", variation_key: "x"), event("evt-00000003", reason: "HACK"), event("short"),
              event("evt-00000004", occurred_at: 2.days.ago.iso8601), event("evt-00000005", occurred_at: "yesterday"), "text", nil ]
      expect(Analytics::Telemetry.new(environment).ingest(bad)).to have_attributes(accepted: 0, rejected: 8)
      expect(MetricReceipt.count).to eq(0)
    end
  end

  describe Analytics::Summary do
    def bucket(count, at:, **values)
      EvaluationBucket.increment!([ { flag_config_id: config.id, bucket_start: at.utc.beginning_of_hour, variant_key: "on", reason: "ROLLOUT", count: count, error_count: 0, latency_sum_ms: count * 2.0, **values } ])
    end

    it "totals, fills gaps and groups" do
      freeze_time do
        bucket(10, at: Time.current)
        bucket(5, at: 3.hours.ago, variant_key: "off", error_count: 1)
        bucket(99, at: 25.hours.ago)
        summary = described_class.new(environment, range: Analytics::Range.find("24h"))
        expect(summary.totals).to have_attributes(count: 15, errors: 1, average_latency_ms: 2.0)
        expect(summary.timeline.size).to eq(24)
        expect(summary.timeline.last.last).to eq(10)
        expect(summary.by_variant).to eq([ [ "on", 10 ], [ "off", 5 ] ])
        expect(summary.by_flag).to eq([ [ flag, 15 ] ])
        expect(described_class.new(environment, range: Analytics::Range.find("7d")).totals.count).to eq(114)
        expect(described_class.new(workspace.environment("staging"), range: Analytics::Range.find("7d")).totals.count).to eq(0)
      end
    end
  end

  describe Retention do
    it "prunes expired counters and receipts but never audit events" do
      EvaluationBucket.increment!([ 100.days.ago, 1.day.ago ].map { |at| { flag_config_id: config.id, bucket_start: at.beginning_of_hour, variant_key: "on", reason: "DEFAULT", count: 1, error_count: 0, latency_sum_ms: 0 } })
      MetricReceipt.create!(environment: environment, event_id: "evt-00000001", expires_at: 1.minute.ago)
      [ 31.days.ago, 29.days.ago ].each { |at| report(config, at: at, on: [ 1, 0 ]) }
      expect { RetentionJob.perform_now }.not_to change(AuditEvent, :count)
      expect(EvaluationBucket.count).to eq(1)
      expect(OutcomeBucket.count).to eq(1)
      expect(MetricReceipt.count).to eq(0)
    end

    it "purges old audit events only for an owner, only in their workspace, and records it" do
      other = TestWorkspace.new
      [ workspace, other ].each { |target| AuditEvent.create!(organization: target.organization, actor: target.user("owner"), action: "old.event", resource_type: "X", created_at: 2.years.ago) }
      expect { described_class.purge_audit!(organization: workspace.organization, membership: workspace.member("admin")) }.to raise_error(Pundit::NotAuthorizedError)
      expect(described_class.purge_audit!(organization: workspace.organization, membership: workspace.member("owner"))).to eq(1)
      expect(AuditEvent.where(action: "old.event").sole.organization).to eq(other.organization)
      expect(AuditEvent.find_by(action: "audit.purged").after).to include("removed" => 1)
      expect { AuditEvent.transaction(requires_new: true) { AuditEvent.where(action: "old.event").delete_all } }.to raise_error(ActiveRecord::StatementInvalid, /append-only/)
    end
  end

  describe "stale flags" do
    it "lists temporary flags untouched for the threshold and exempts permanent ones" do
      permanent = workspace.flag(key: "ops-switch", lifecycle: "permanent")
      travel 31.days do
        fresh = workspace.flag(key: "fresh")
        expect(workspace.project.feature_flags.stale(30)).to contain_exactly(flag)
        expect([ permanent, fresh ]).to all(be_persisted)
      end
    end
  end
end
