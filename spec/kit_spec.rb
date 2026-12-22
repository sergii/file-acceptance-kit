# frozen_string_literal: true

require "tmpdir"
require "open3"
require_relative "../fixtures/generate"
require_relative "../examples/rails-rspec/file_acceptance_loader"
require_relative "../examples/rails-rspec/audit_correlation_middleware"
require_relative "../examples/rails-rspec/file_acceptance_report"

RSpec.describe "Portable file contract" do
  around do |example|
    Dir.mktmpdir("file-kit") do |dir|
      @dir = dir
      example.run
    end
  end

  before do
    stub_const("Fixtures::ROOT", @dir)
    stub_const("FileAcceptanceLoader::GENERATED", @dir)
  end

  def generate(type = "png")
    expect { Fixtures.generate(max_bytes: 1024, format: type, scale: false) }.to output(/31 fixtures/).to_stdout
    File.read(File.join(@dir, "manifest.json"))
  end

  def load_profile(name = "public_image")
    text = File.read(File.join(FileAcceptanceLoader::ROOT, "profiles", "#{name}.toml"))
    path = File.join(@dir, "profile.toml")
    File.write(path, text.sub(/^max_file_bytes = \d+$/, "max_file_bytes = 1024"))
    FileAcceptanceLoader.new(path)
  end

  def decisions(loader, id)
    loader.cases.select { |item| item["id"] == id }.map { |item| item.dig("expect", "decision") }
  end

  it "reproduces the manifest and verifies every artifact" do
    first = generate
    expect(generate).to eq(first)
    records = JSON.parse(first).fetch("fixtures")
    records.each_value do |item|
      path = File.join(@dir, item.fetch("path"))
      expect(File.size(path)).to eq(item["bytes"])
      expect(Digest::SHA256.file(path).hexdigest).to eq(item["sha256"])
    end
    expect(records["av.txt"]["sha256"]).to eq("275a021bbfb6489e54d471899f7db9d1663fc695ec2fe2a2c4538aabf651fd0f")
    expect(records["long_utf8.pdf"]["upload_filename"].bytesize).to eq(284)
  end

  %w[public_image private_document bulk_import].each do |name|
    it "binds #{name} to decodable inclusive boundaries and one excess part" do
      generate(name == "bulk_import" ? "csv" : "png")
      loader = load_profile(name)
      items = loader.cases
      sizes = items.select { |item| item["id"].match?(/\ASCALE-00[123]\z/) }
      expect(sizes.map { |s| File.size(loader.path_for(s["fixture"])) }).to eq([1023, 1024, 1025])
      expect(sizes.map { |s| s.dig("expect", "decision") }).to eq(%w[accept accept reject])
      batch = items.find { |item| item["operation"] == "batch" }
      expect(batch.dig("expect", "batch_count")).to eq(loader.policy["max_batch_files"] + 1)
      expect(batch.dig("expect", "decision")).to eq("reject")
      items.reject { |item| item["tags"].include?("scale") }.each do |item|
        expect(File.file?(loader.path_for(item["fixture"]))).to be(true)
      end
    end
  end

  it "resolves the same catalog under different rules" do
    generate
    loader = load_profile
    expect(decisions(loader, "FMT-001")).to eq(["accept"] * 3)
    expect(decisions(loader, "FMT-004")).to eq(%w[reject reject])
    expect(decisions(loader, "FNAME-001")).to eq(["reject"])
    loader.policy["allow_extensionless"] = true
    expect(decisions(loader, "FNAME-001")).to eq(["accept"])
    expect(decisions(loader, "LIFE-001")).to eq(["reject"])
    expect(decisions(loader, "LIFE-005")).to be_empty
    private_loader = load_profile("private_document")
    expect(decisions(private_loader, "FMT-004")).to eq(%w[accept accept])
    expect(decisions(private_loader, "FNAME-003")).to eq(%w[accept accept])
    names = private_loader.cases.select { |item| item["id"] == "FNAME-003" }
    expect(names.map { |item| item.dig("expect", "max_stored_filename_bytes") }).to eq([200, 200])
    private_loader.policy["filename_overflow_policy"] = "reject"
    expect(decisions(private_loader, "FNAME-003")).to eq(%w[reject reject])
    expect(decisions(private_loader, "FNAME-004")).to eq(["reject"])
    expect(decisions(private_loader, "LIFE-001")).to eq(["accept"])
    expect(decisions(private_loader, "LIFE-005")).to eq(["reject"])
    expect(decisions(private_loader, "SEC-007")).to eq(["reject"])
    expect(decisions(private_loader, "SEC-003")).to eq(%w[reject reject])
  end

  it "keeps orientation evidence independent from GPS evidence" do
    generate
    items = load_profile.cases.to_h { |item| [item["id"], item.fetch("expect")] }
    expect(items["FMT-006"]).to include("normalize_orientation" => true, "byte_fidelity_sha256" => false)
    expect(items["FMT-006"]).not_to have_key("strip_gps_exif")
    expect(items["SEC-006"]).to include("strip_gps_exif" => true, "byte_fidelity_sha256" => false)
    expect(items["SEC-006"]).not_to have_key("normalize_orientation")
  end

  it "selects an allowed AV container and still requires a scanner result" do
    generate
    expect(decisions(load_profile, "SEC-007")).to be_empty
    %w[private_document bulk_import].zip(%w[av.pdf av.zip]).each do |name, carrier|
      generate("csv") if name == "bulk_import"
      loader = load_profile(name)
      rows = loader.cases.select { |item| item["id"] == "SEC-007" }
      expect(rows.size).to eq(1)
      expect(rows.first.dig("fixture", "generator")).to eq(carrier)
      expect(loader.allowed?(rows.first.fetch("fixture"))).to be(true)
      expect(rows.first.fetch("expect")).to include("decision" => "reject", "require_scan_evidence" => true)
    end
  end

  it "applies the CSV encoding allowlist and distinguishes mobile images from CMYK JPEGs" do
    generate
    loader = load_profile
    expect(decisions(loader, "FMT-009")).to eq(%w[reject reject])
    expect(decisions(loader, "FMT-010")).to eq(["accept"])
    generate("csv")
    loader = load_profile("bulk_import")
    expect(decisions(loader, "FMT-011")).to eq(%w[reject reject])
    loader.policy["allowed_csv_encodings"] << "Windows-1252"
    expect(decisions(loader, "FMT-011")).to eq(%w[accept reject])
  end

  it "uses 101 distinct files to exceed the bulk limit by one" do
    stub_const("Fixtures::SCALE", { "load_5" => 1024, "load_50" => 1024 })
    expect { Fixtures.generate(max_bytes: 1024, format: "csv", scale: true) }.to output(/133 fixtures/).to_stdout
    loader = load_profile("bulk_import")
    item = loader.cases.find { |row| row["operation"] == "batch" }
    paths = loader.batch_paths(item["fixture"], item.dig("expect", "batch_count"))
    expect(paths.map { |path| Digest::SHA256.file(path).hexdigest }.uniq.length).to eq(101)
  end

  it "accepts a symlinked ancestor of the fixture directory" do
    generate
    Dir.mktmpdir("alias") do |base|
      link = File.join(base, "var")
      File.symlink(File.dirname(@dir), link)
      stub_const("FileAcceptanceLoader::GENERATED", File.join(link, File.basename(@dir)))

      path = load_profile.path_for("generator" => "photo.jpg")
      expect(path).to eq(File.realpath(File.join(@dir, "photo.jpg")))
    end
  end

  it "rejects a symlink replacing the fixture directory itself" do
    generate
    link = File.join(@dir, "redirect")
    File.symlink(@dir, link)
    stub_const("FileAcceptanceLoader::GENERATED", link)
    loader = load_profile
    expect { loader.path_for("generator" => "photo.jpg") }.to raise_error("Unsafe fixture path")
  end

  it "rejects a fixture symlink outside the directory even with matching bytes" do
    generate
    loader = load_profile
    Dir.mktmpdir("outside") do |outside|
      photo = File.join(@dir, "photo.jpg")
      target = File.join(outside, "photo.jpg")
      FileUtils.mv(photo, target)
      File.symlink(target, photo)
      expect { loader.path_for("generator" => "photo.jpg") }.to raise_error("Unsafe fixture path")
    end
  end

  it "rejects mismatched materialization and tampered bytes" do
    generate
    expect { load_profile("bulk_import") }.to raise_error(/Regenerate/)
    loader = load_profile
    File.binwrite(File.join(@dir, "photo.jpg"), "changed")
    expect { loader.path_for("generator" => "photo.jpg") }.to raise_error(/Fixture changed/)
  end

  it "catches duplicated IDs and missing generators before any request" do
    root = FileAcceptanceLoader::ROOT
    %w[kit.toml schema cases profiles telemetry fixtures bin lib sequences].each { |name| FileUtils.cp_r(File.join(root, name), @dir) }
    cases = File.join(@dir, "cases", "01_baseline_formats.toml")
    contents = File.read(cases)
    { 'FMT-002' => ['FMT-001', /duplicate case/], 'photo.jpg' => ['absent.jpg', /unknown generator/] }.each do |from, (to, error)|
      File.write(cases, contents.sub(from, to))
      output, status = Open3.capture2e(RbConfig.ruby, "bin/validate-kit", chdir: @dir)
      expect(status.success?).to be(false)
      expect(output).to match(error)
    end
  end

  it "reports failed and blocked evidence separately from verified successes" do
    writer = FileAcceptanceReport.new(run_id: "run", profile_id: "images", target_app: "test", directory: @dir)
    item = { "id" => "FMT-001", "severity" => "high", "expect" => { "decision" => "accept" } }
    [nil, RuntimeError.new("private details"), "Missing evidence"].each_with_index do |value, i|
      pending = value if value.is_a?(String)
      result = double(pending_message: pending)
      example = double(execution_result: result, exception: (value if value.is_a?(Exception)))
      writer.record(item.merge("variant" => i + 1), example, 201, http_verified: i != 1)
    end
    writer.write
    text = File.read(File.join(@dir, "run-images.json"))
    expect(text).not_to include("private details")
    summary = JSON.parse(text).fetch("summary")
    expect(summary["http_verified_count"]).to eq(2)
    expect(summary["pass_rate"]).to eq(0.5)
    expect(summary["by_status"]).to eq("pass" => 1, "fail" => 1, "blocked" => 1, "skipped" => 0)
    expect(File.read(File.join(@dir, "run-images.md"))).to include("2 of 3 inputs verified")
  end

  it "isolates disabled and production requests even with valid-looking IDs" do
    stub_const("Appsignal", Class.new { def self.add_tags(tags); end })
    allow(Appsignal).to receive(:add_tags)
    app = AuditCorrelationMiddleware.new(->(_) { [200, {}, []] })
    env = { "HTTP_X_AUDIT_RUN_ID" => "test", "HTTP_X_AUDIT_CASE_ID" => "FMT-001" }
    original = ENV.to_h
    begin
      ENV["RACK_ENV"] = "test"
      ENV["RAILS_ENV"] = "test"
      ENV.delete("FILE_AUDIT")
      app.call(env)
      ENV["FILE_AUDIT"] = "1"
      ENV["RAILS_ENV"] = "production"
      app.call(env)
      ENV["RAILS_ENV"] = "test"
      ENV["RACK_ENV"] = ""
      app.call(env.merge("HTTP_X_AUDIT_RUN_ID" => "bad\nrun"))
      app.call(env)
      expect(Appsignal).to have_received(:add_tags).once.with("audit_run_id" => "test", "audit_case_id" => "FMT-001")
    ensure
      ENV.replace(original)
    end
  end
end
