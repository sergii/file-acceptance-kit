# frozen_string_literal: true

require "digest"
require "json"
require "tomlrb"

class FileAcceptanceLoader
  ROOT = File.expand_path("../..", __dir__)
  CONFIG = Tomlrb.load_file(File.join(ROOT, "kit.toml"))
  GENERATED = File.join(ROOT, CONFIG.fetch("generated_dir"))
  attr_reader :profile, :policy, :manifest

  def initialize(profile_path)
    @profile = Tomlrb.load_file(File.expand_path(profile_path, ROOT))
    @policy = profile.fetch("policy")
    @manifest = JSON.parse(File.read(File.join(GENERATED, "manifest.json")))
    type = policy["allowed_mime_types"].include?("image/png") ? "png" : "csv"
    limit = policy.fetch("max_file_bytes")
    return if manifest.values_at("max_file_bytes", "format") == [limit, type]

    raise "Regenerate fixtures: bin/generate-fixtures --max-bytes=#{limit} --format=#{type}"
  end

  def cases(only: nil)
    Dir[File.join(ROOT, "cases/*.toml")].sort.flat_map do |path|
      Tomlrb.load_file(path).fetch("case").flat_map do |entry|
        next [] if only && !only.include?(entry.fetch("id"))

        inputs = [entry.fetch("fixture"), *entry["variants"]]
        if entry.dig("expect", "decision") == "by_policy:require_antivirus"
          next [] unless policy.fetch("require_antivirus")

          selected = inputs.index { |input| allowed?(input) }
          raise "No allowed antivirus carrier for #{entry['id']}" unless selected
        end
        inputs.each_with_index.filter_map do |fixture, i|
          next if selected && i != selected
          next unless applicable?(entry, fixture)

          item = entry.except("variants").merge("fixture" => fixture, "variant" => i + 1)
          item["expect"] = resolve(item)
          item
        end
      end
    end
  end

  def path_for(fixture)
    if fixture["static"]
      dir = File.join(ROOT, "fixtures/static")
      name = fixture.fetch("static")
    else
      dir = GENERATED
      record = manifest.fetch("fixtures").fetch(fixture.fetch("generator"))
      name = record.fetch("path")
    end
    # Ancestors such as /var on macOS may be aliases. Keep the fixture root fixed.
    raise "Unsafe fixture path" if File.symlink?(dir)

    root = File.realpath(dir)
    path = File.realpath(File.join(root, name))
    raise "Unsafe fixture path" unless File.dirname(path) == root
    return path unless record

    unless File.size(path) == record.fetch("bytes") && Digest::SHA256.file(path).hexdigest == record.fetch("sha256")
      raise "Fixture changed: #{name}"
    end
    expected = fixture["bytes"]
    expected = policy["max_file_bytes"] + fixture["delta"] if fixture.key?("delta")
    raise "Wrong fixture size: #{name}" if expected && expected != record["bytes"]
    if record["upload_filename"] && record["upload_filename"] != fixture.fetch("upload_filename")
      raise "Generated filename mismatch: #{name}"
    end
    path
  end

  def batch_paths(fixture, count)
    raise "Generate with --scale" unless manifest["scale"]
    raise "Generate extra batch members for this limit" unless (2..101).cover?(count)

    paths = [path_for(fixture)]
    1.upto(count - 1) do |i|
      key = format("batch_%03d.%s", i, manifest.fetch("format"))
      paths << path_for("generator" => key)
    end
    raise "Batch member exceeds file limit" if paths.any? { |p| File.size(p) > policy.fetch("max_file_bytes") }
    raise "Duplicate batch data" unless paths.map { |p| Digest::SHA256.file(p).hexdigest }.uniq.size == count

    paths
  end

  def allowed?(fixture)
    if fixture["declared_mime"] == "text/csv"
      return false unless policy.fetch("allowed_csv_encodings", ["UTF-8"]).include?(fixture.fetch("csv_encoding", "UTF-8"))
    end
    ext = File.extname(fixture.fetch("upload_filename")).delete_prefix(".").downcase
    policy.fetch("allowed_mime_types").include?(fixture.fetch("declared_mime")) &&
      (ext.empty? ? policy.fetch("allow_extensionless") : policy.fetch("allowed_extensions").include?(ext))
  end

  def applicable?(entry, fixture)
    return false if entry["tags"].include?("private") && profile.dig("profile", "visibility") != "private"
    return false if entry["operation"] != "upload" && !allowed?(fixture)
    return true unless entry["id"].start_with?("SCALE-")

    File.extname(fixture["upload_filename"]) == ".#{manifest.fetch('format')}"
  end

  def resolve(item)
    fixture = item.fetch("fixture")
    checks = item.fetch("expect").dup
    rule = checks.fetch("decision")
    key = rule.delete_prefix("by_policy:")
    if rule.start_with?("by_policy:")
      value = policy.fetch(key)
      case key
      when "require_antivirus"
        checks["require_scan_evidence"] = value
        rule = "reject"
      when "max_batch_files"
        checks["batch_count"] = value + fixture.fetch("batch_delta")
        rule = "reject" if checks["batch_count"] > value
      when "rename_policy"
        checks["rename_policy"] = value
        rule = value == "preserve_extension" ? "reject" : "accept"
      when "allow_encrypted_pdf", "allow_extensionless"
        rule = "reject" unless value
      when "max_filename_bytes", "max_file_bytes"
        # Enforced for every input below.
      else
        raise "Unsupported policy: #{key}"
      end
    end
    if %w[upload concurrent].include?(item["operation"])
      size = if fixture["static"]
               File.size(path_for(fixture))
             else
               manifest.fetch("fixtures")[fixture["generator"]]&.fetch("bytes") || fixture.fetch("bytes")
             end
      if !allowed?(fixture)
        rule = "reject"
        checks["expected_error_bucket"] = "unsupported_format" if checks.key?("expected_error_bucket")
      elsif fixture["upload_filename"].bytesize > policy.fetch("max_filename_bytes")
        if policy.fetch("filename_overflow_policy") == "truncate" && rule != "reject"
          checks["max_stored_filename_bytes"] = policy["max_filename_bytes"]
          checks["stored_filename_utf8_valid"] = checks["preserve_extension"] = true
        else
          rule = "reject"
        end
      end
      rule = "reject" if size && size > policy.fetch("max_file_bytes")
      if checks["strip_gps_exif"] || checks["normalize_orientation"]
        sanitize = policy.fetch("strip_exif_metadata")
        checks["strip_gps_exif"] = sanitize if checks.key?("strip_gps_exif")
        checks["normalize_orientation"] = sanitize if checks.key?("normalize_orientation")
        checks["byte_fidelity_sha256"] = !sanitize
      end
      checks["storage_object_created"] = false if rule == "reject"
    end
    if rule == "reject"
      checks.delete("byte_fidelity_sha256")
    else
      checks.delete("expected_error_bucket")
    end
    checks["decision"] = rule.start_with?("by_") ? "accept" : rule
    checks
  end
end
