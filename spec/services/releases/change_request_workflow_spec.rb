require "rails_helper"

RSpec.describe Releases::ChangeRequestWorkflow do
  let(:workspace) { TestWorkspace.new }
  let(:flag) { workspace.flag }
  let(:config) { workspace.config(flag, "production") }

  def propose(by: "developer", submit: true, &change)
    change ||= ->(snapshot) { snapshot.merge("enabled" => true) }
    described_class.propose!(config: config, membership: workspace.member(by), base_version_id: config.current_version_id, reason: "Launch", submit: submit, &change)
  end

  def as(role, request) = described_class.new(request, workspace.member(role))

  it "applies exactly the reviewed snapshot as a new version" do
    request = propose
    as("release_manager", request).approve!(note: "Looks right")
    expect(config.reload).not_to be_enabled

    as("release_manager", request).apply!
    expect(config.reload).to be_enabled
    expect(config.current_version).to have_attributes(version_number: 2, change_kind: "approved_change", checksum: request.proposed_checksum)
    expect(request.reload).to have_attributes(state: "applied", applied_version: config.current_version, reviewer: workspace.user("release_manager"))
  end

  it "does not let the requester approve, whatever their role" do
    %w[owner release_manager].each do |role|
      request = propose(by: role)
      expect { as(role, request).approve! }.to raise_error(Pundit::NotAuthorizedError)
      as(role, request).cancel!
    end
  end

  it "keeps drafts out of review until they are submitted" do
    draft = propose(submit: false)
    expect(draft).to be_draft
    expect { as("release_manager", draft).approve! }.to raise_error(DomainError::InvalidState)
    expect { as("admin", draft).submit! }.to raise_error(Pundit::NotAuthorizedError)
    expect(as("developer", draft).submit!).to be_pending
  end

  it "closes every other open request as soon as the version moves" do
    first = propose
    second = propose(by: "admin") { |snapshot| snapshot.merge("default_variation" => "on") }
    as("owner", second).approve!
    as("owner", first).approve!
    as("owner", first).apply!

    expect(second.reload).to be_stale
    expect { as("owner", second).apply! }.to raise_error(DomainError::StaleVersion)
    expect(config.reload.current_version.version_number).to eq(2)
  end

  it "refuses to propose from an outdated base" do
    old = config.current_version_id
    workspace.configure(config, enabled: true)
    expect {
      described_class.propose!(config: config, membership: workspace.member("developer"), base_version_id: old, reason: "x") { |snapshot| snapshot.merge("enabled" => false) }
    }.to raise_error(DomainError::StaleVersion)
  end

  it "refuses a proposal that changes nothing or is invalid" do
    expect { propose { |snapshot| snapshot } }.to raise_error(DomainError::InvalidState, /Nothing to propose/)
    expect { propose { |snapshot| snapshot.merge("off_variation" => "gone") } }.to raise_error(DomainError::Invalid)
    expect(ChangeRequest.count).to eq(0)
  end

  it "needs a reason to reject and can reject after approval" do
    request = propose
    expect { as("owner", request).reject!(note: " ") }.to raise_error(DomainError::Invalid)
    as("release_manager", request).approve!
    expect(as("owner", request).reject!(note: "Freeze this week")).to have_attributes(state: "rejected", review_note: "Freeze this week")
    expect { as("owner", request).apply! }.to raise_error(DomainError::InvalidState)
  end

  it "records each step in the audit log without copying rule values" do
    request = propose { |snapshot| snapshot.merge("rules" => [ rule("VIP", condition("targeting_key", "in", %w[customer-77]), { "variation" => "on" }) ]) }
    as("owner", request).approve!
    as("owner", request).apply!
    events = AuditEvent.where(organization: workspace.organization).order(:id)
    expect(events.pluck(:action).last(4)).to eq(%w[change_request.submitted change_request.approved flag_config.approved_change change_request.applied])
    expect(events.map { |event| [ event.before, event.after ].to_json }.join).not_to include("customer-77")
    expect(events.find_by(action: "flag_config.approved_change").after["rules"].first).to include("[1 value hidden]")
  end
end
