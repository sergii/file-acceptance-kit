# frozen_string_literal: true

require "tmpdir"
require "open3"
require "fileutils"

RSpec.describe "Product catalog" do
  def catalog(dir, mode = "--check")
    Open3.capture2e(RbConfig.ruby, "bin/file-catalog", mode, chdir: dir)
  end

  def copy_catalog
    Dir.mktmpdir("catalog") do |dir|
      %w[bin docs config cases profiles].each do |name|
        FileUtils.cp_r(File.join(__dir__, "..", name), dir)
      end
      yield dir
    end
  end

  it "keeps the checked-in tables consistent with policies and case IDs" do
    output, status = catalog(File.expand_path("..", __dir__))
    expect(status.success?).to be(true), output
  end

  it "renders a separate host catalog using the shared cases" do
    Dir.mktmpdir("product") do |dir|
      root = File.expand_path("..", __dir__)
      %w[config profiles].each { |name| FileUtils.cp_r(File.join(root, name), dir) }
      output, status = Open3.capture2e({ "FILE_KIT_PROJECT" => dir }, RbConfig.ruby, "bin/file-catalog", "--write", chdir: root)
      expect(status.success?).to be(true), output
      catalog = File.join(dir, "docs/files/catalog.md")
      expect(File.read(catalog)).to include("FMT-009")
      expect(Dir.exist?(File.join(dir, "cases"))).to be(false)
    end
  end

  it "detects a changed limit and renders it from the profile" do
    copy_catalog do |dir|
      profile = File.join(dir, "profiles/private_document.toml")
      File.write(profile, File.read(profile).sub(/^max_file_bytes = .*$/, "max_file_bytes = 12582912"))
      output, status = catalog(dir)
      expect(status.success?).to be(false)
      expect(output).to include("Stale")
      expect(catalog(dir, "--write").last.success?).to be(true)
      expect(File.read(File.join(dir, "docs/files/catalog.md"))).to include("12 MiB")
      expect(catalog(dir).last.success?).to be(true)
    end
  end

  it "rejects broken references and ambiguous user instructions" do
    copy_catalog do |dir|
      slots = File.join(dir, "config/file_slots.toml")
      original = File.read(slots)
      %w[private_document FMT-001].each do |key|
        File.write(slots, original.sub(key, "unknown_reference"))
        output, status = catalog(dir)
        expect(status.success?).to be(false)
        expect(output).to include("unknown_reference")
      end
      File.write(slots, original)
      errors = File.join(dir, "config/file_errors.toml")
      File.write(errors, File.read(errors).sub("storage_timeout", "file_limit_exceeded"))
      output, status = catalog(dir)
      expect(status.success?).to be(false)
      expect(output).to include("Repeated reason file_limit_exceeded")
    end
  end
end
