# frozen_string_literal: true

require "tmpdir"
require "open3"
require "fileutils"
require_relative "../fixtures/generate"
require_relative "../examples/rails-rspec/file_acceptance_loader"
require_relative "../lib/file_sequence"
require_relative "../lib/sequence_verifier"

RSpec.describe FileSequence do
  around do |example|
    Dir.mktmpdir do |dir|
      @dir = dir
      example.run
    end
  end

  before do
    stub_const("Fixtures::ROOT", @dir)
    stub_const("FileAcceptanceLoader::GENERATED", @dir)
  end

  def model(profile = "private_document")
    format = profile == "bulk_import" ? "csv" : "png"
    expect { Fixtures.generate(max_bytes: 1024, format: format, scale: false) }.to output.to_stdout
    path = File.join(@dir, "profile.toml")
    text = File.read(File.join(FileAcceptanceLoader::ROOT, "profiles", "#{profile}.toml"))
    File.write(path, text.sub(/^max_file_bytes = \d+$/, "max_file_bytes = 1024"))
    @loader = FileAcceptanceLoader.new(path)
    described_class.new(@loader)
  end

  # Simulate one isolated attachment. Derive observations without reading expectations.
  def observe(plan)
    active = nil
    pending = nil
    observations = plan.fetch("operations").map do |step|
      row = step.slice("index", "op").merge("http_status" => 200, "clean_response" => true)
      case step["op"]
      when "start", "resume"
        row["premature_access"] = false
      when "interrupt"
        row.merge!("http_status" => nil, "interrupted" => true, "premature_access" => false)
      when "transfer", "replace"
        input = plan["inputs"].fetch(step["input"])
        pending = File.binread(@loader.path_for(input["fixture"]))
        if step["op"] == "replace"
          active = pending
          row["scan_clean"] = true
        else
          row["premature_access"] = false
        end
      when "confirm", "confirm_again"
        row["same_attachment"] = active == pending
        active = pending
        row["scan_clean"] = true
      when "download"
        row["sha256"] = Digest::SHA256.hexdigest(active)
      when "cross_tenant"
        row.merge!("http_status" => 403, "content_exposed" => false)
      when "rename"
        row["display_name"] = step["name"]
      when "delete"
        active = nil
      when "check_deleted"
        row.merge!("http_status" => 404, "storage_status" => 404, "purge_ms" => 250, "orphans" => 0, "dangling" => 0)
      else
        raise "Unexpected step"
      end
      row.merge("active_count" => active ? 1 : 0)
    end
    { "plan_id" => plan["plan_id"], "observations" => observations }
  end

  %w[private_document public_image bulk_import].each do |profile|
    it "finishes deterministic traces with matching byte evidence for #{profile}" do
      engine = model(profile)
      plans = 100.times.map { |seed| engine.plan(seed: seed, steps: 16) }
      expect(plans.first).to eq(engine.plan(seed: 0, steps: 16))
      operations = plans.map { |p| p["operations"].map { |row| row["op"] } }
      expect(operations.uniq.length).to be > 20
      expect(operations.flatten.include?("cross_tenant")).to eq(profile != "public_image")
      expect(operations.flatten).to include("confirm_again", "resume", "rename", "replace")
      plans.each do |plan|
        expect(plan["operations"].last["op"]).to eq("check_deleted")
        expect(SequenceVerifier.verify(plan, observe(plan))["status"]).to eq("pass")
      end
    end
  end

  it "uses accepted PDF variants when the profile excludes PNG and CSV" do
    model
    @loader.policy["allowed_mime_types"] = ["application/pdf"]
    plan = described_class.new(@loader).plan(scenario: "SEQ-002")
    expect(plan["inputs"].map { |input| input["ref"] }).to eq(%w[FMT-004/1 FMT-004/2])
    @loader.policy["allowed_mime_types"] = ["image/webp"]
    expect { described_class.new(@loader) }.to raise_error(/No distinct allowed/)
  end

  it "checks all fixed paths and excludes private checks on public profiles" do
    engine = model
    %w[SEQ-001 SEQ-002 SEQ-003].each do |id|
      plan = engine.plan(scenario: id)
      expect(SequenceVerifier.verify(plan, observe(plan))["status"]).to eq("pass")
    end
    expect { model("public_image").plan(scenario: "SEQ-003") }.to raise_error(/Private profile/)
  end

  it "catches duplicate confirmation and missing scan evidence separately" do
    plan = model.plan(scenario: "SEQ-001")
    data = observe(plan)
    rows = data["observations"]
    rows[4].delete("scan_clean")
    expect(SequenceVerifier.verify(plan, data)).to include("status" => "blocked", "missing" => ["5.confirm.scan_clean"])
    rows[5]["active_count"] = 2
    rows[1]["http_status"] = 500
    expect(SequenceVerifier.verify(plan, data)).to include("status" => "fail",
      "failed" => ["2.interrupt.http_status", "6.confirm_again.active_count"])
  end

  it "rejects stale downloads, tenant leaks and unverified deletion without echoing evidence" do
    plan = model.plan(scenario: "SEQ-003")
    data = observe(plan)
    rows = data["observations"]
    rows[4]["content_exposed"] = true
    rows[7]["sha256"] = rows[3]["sha256"]
    rows.last.merge!("storage_status" => 200, "purge_ms" => 86_400_001, "orphans" => 1, "raw" => "secret")
    result = SequenceVerifier.verify(plan, data)
    expect(result["failed"]).to eq(%w[5.cross_tenant.content_exposed 8.download.sha256
                                     10.check_deleted.storage_status 10.check_deleted.orphans 10.check_deleted.purge_ms])
    expect(result.to_json).not_to include("secret")
  end

  it "rejects mismatched evidence, missing steps and out-of-order rows" do
    engine = model
    plan = engine.plan(seed: 22)
    data = observe(plan)
    expect { SequenceVerifier.verify(engine.plan(seed: 23), data) }.to raise_error(/another plan/)
    data["observations"].pop
    expect(SequenceVerifier.verify(plan, data)["status"]).to eq("blocked")
    data["observations"].reverse!
    expect { SequenceVerifier.verify(plan, data) }.to raise_error(/order/)
  end

  it "replays the CLI plan and returns distinct exit statuses for actual checks" do
    model
    root = FileAcceptanceLoader::ROOT
    kit = File.join(@dir, "kit")
    FileUtils.mkdir_p(kit)
    %w[bin cases examples fixtures lib sequences kit.toml].each { |name| FileUtils.cp_r(File.join(root, name), kit) }
    FileUtils.mkdir_p(File.join(kit, ".generated"))
    Dir[File.join(@dir, "*")].select { |f| File.file?(f) }.each { |f| FileUtils.cp(f, File.join(kit, ".generated")) }
    args = [RbConfig.ruby, "bin/file-sequence", "--profile", "../profile.toml", "--seed", "42"]
    stdout, status = Open3.capture2e(*args, chdir: kit)
    expect(status.success?).to be(true), stdout
    plan = JSON.parse(stdout)
    data = observe(plan)
    [0, 2, 1].each do |code|
      data["observations"].pop if code == 2
      data["observations"].first["http_status"] = 502 if code == 1
      File.write(File.join(kit, "observed.json"), JSON.generate(data))
      stdout, status = Open3.capture2e(*args, "--evidence", "observed.json", chdir: kit)
      expect(status.exitstatus).to eq(code), stdout
      expect(JSON.parse(stdout)["status"]).to eq(%w[pass fail blocked][code])
    end
  end

  it "checks catalog references, transitions, bounds and fixture integrity" do
    source = Tomlrb.load_file(described_class::CATALOG)
    refs = source["pairs"].flatten
    expect { described_class.validate!(source, []) }.to raise_error(/reference/)
    source["sequence"].first["operations"] = %w[start delete]
    expect { described_class.validate!(source, refs) }.to raise_error(/Invalid step/)
    engine = model
    expect { engine.plan(seed: 1, steps: 129) }.to raise_error(/128/)
    expect { engine.plan(seed: -1) }.to raise_error(/seed/)
    File.binwrite(File.join(@dir, "rgb.png"), "changed")
    expect { described_class.new(@loader) }.to raise_error(/Fixture changed/)
  end
end
