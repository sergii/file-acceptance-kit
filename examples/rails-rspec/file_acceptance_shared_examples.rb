# frozen_string_literal: true

require "rack/test"
require "securerandom"
require "uri"
require_relative "file_acceptance_loader"
require_relative "file_acceptance_report"

module FileAcceptanceHTTP
  LEAK = %r{Traceback \(most recent|\.rb:\d+:in |/var/www/|/home/[^/]+/|/app/(?:models|controllers)/|SQLSTATE|ActiveRecord::|Errno::|Encoding::CompatibilityError|<pre[^>]*>.*backtrace}im
  REJECTIONS = [400, 413, 415, 422].freeze

  def check_http(reply, checks)
    @audit_status = reply.status
    expect(reply.status).to be < 500
    return if reply.status == 200 && reply.media_type.to_s.match?(%r{\A(?:image/|application/(?:pdf|zip))})

    body = reply.body.b
    expect(body).not_to match(LEAK)
    Array(checks["must_not_raise"]).each { |error| expect(body).not_to include(error) }
  end

  def fetch_audit_download(url, headers, checks, hosts, external_get)
    if url.is_a?(String) && %r{\A/(?![/\\])}.match?(url)
      get url, headers: headers
      return response unless [301, 302, 303, 307, 308].include?(response.status)

      check_http(response, checks)
      url = response.headers["Location"]
    end

    # Never replay Rails session headers or follow redirects in the external client.
    uri = URI.parse(url.to_s)
    trusted = uri.is_a?(URI::HTTPS) && uri.port == 443 && !uri.userinfo && !uri.fragment &&
              uri.host && hosts.include?(uri.host.downcase)
    raise "Untrusted download destination" unless trusted && external_get

    external_get.call(uri)
  rescue URI::InvalidURIError
    raise "Invalid download destination"
  end

  def check_download(reply, fixture, path, checks, disposition_policy)
    check_http(reply, checks)
    expect(reply.status).to eq(200)
    expect(reply.media_type).to eq(fixture["declared_mime"])
    expect(reply.headers["X-Content-Type-Options"]).to eq("nosniff")
    disposition = reply.headers["Content-Disposition"].to_s
    raster = %w[image/jpeg image/png image/webp].include?(reply.media_type)
    inline = disposition_policy == "inline_safe" && (raster || reply.media_type == "application/pdf")
    unless inline && raster && reply.headers["Content-Disposition"].nil?
      pattern = inline ? /\A(?:attachment|inline)(?:\s*;|\z)/i : /\Aattachment(?:\s*;|\z)/i
      expect(disposition).to match(pattern)
    end
    expect(disposition).not_to match(/[\r\n\x00]|(?:\.\.[\\\/])/)
    if checks["byte_fidelity_sha256"]
      expect(Digest::SHA256.hexdigest(reply.body.b)).to eq(Digest::SHA256.file(path).hexdigest)
    end
    if checks["strip_gps_exif"] || checks["normalize_orientation"]
      expect(reply.body.b).to start_with("\xff\xd8".b)
      expect(Digest::SHA256.hexdigest(reply.body.b)).not_to eq(Digest::SHA256.file(path).hexdigest)
    end
  end

  def audit_files(fixture, paths)
    paths.each_with_index.map do |path, i|
      name = fixture.fetch("upload_filename")
      name = "#{i + 1}-#{name}" if paths.length > 1
      # Never pass the upload name to Tempfile or the filesystem.
      Rack::Test::UploadedFile.new(StringIO.new(File.binread(path)), fixture.fetch("declared_mime"), true,
                                   original_filename: name)
    end
  end

  def check_filename(observed, fixture, limit)
    name = observed["stored_filename"]
    skip "Missing evidence for stored_filename" unless name

    name = name.dup.force_encoding(Encoding::UTF_8)
    expect(name.valid_encoding?).to be(true)
    expect(name.bytesize).to be_between(1, limit)
    ext = File.extname(fixture.fetch("upload_filename"))
    expect(File.extname(name).downcase).to eq(ext.downcase)
    expect(name.bytesize).to be > ext.bytesize
  end

  def check_operation(data, driver, error_bucket)
    item = data.fetch(:item)
    checks = item.fetch("expect")
    skip "No driver for #{item['operation']}" unless driver

    result = instance_exec(data, &driver)
    reply = result.fetch(:response)
    if reply
      check_http(reply, checks)
      default = checks["decision"] == "reject" ? REJECTIONS : (200..299)
      expect(checks.fetch("allowed_http_statuses", default)).to include(reply.status)
    else
      expect(item["operation"]).to eq("interrupt")
    end
    required = checks.except("never_http_5xx", "no_stacktrace_leak", "allowed_http_statuses", "expected_error_bucket")
    if error_bucket && checks["expected_error_bucket"]
      if reply
        expect(error_bucket.call(reply)).to eq(checks["expected_error_bucket"])
      else
        required["user_error_key"] = checks["expected_error_bucket"]
      end
    end
    @http_verified = true if reply
    check_evidence(result.fetch(:observed), required)
  end

  def check_evidence(observed, required)
    missing = required.keys - observed.keys
    required.except(*missing).each do |key, expected|
      expect(observed.fetch(key)).to eq(expected), "Incorrect #{key}"
    end
    skip "Missing evidence for #{missing.join(', ')}" unless missing.empty?
  end
end

RSpec.shared_examples "file acceptance contract" do |endpoint:, profile_path:, param:, auth_headers: {},
    download: nil, observe: nil, drive: nil, enable: [], target_app: "local", reports: "reports",
    cdn_hosts: [], external_get: nil, error_bucket: nil, telemetry: nil, run_id: ENV.fetch("AUDIT_RUN_ID") { SecureRandom.uuid }|

  environment = defined?(Rails) && Rails.respond_to?(:env) ? Rails.env.to_s : ENV["RACK_ENV"]
  raise "Use isolated Rails tests only" unless environment == "test"
  raise "Invalid run ID" unless /\A[A-Za-z0-9_-]{1,64}\z/.match?(run_id)
  loader = FileAcceptanceLoader.new(profile_path)
  profile_id = loader.profile.fetch("profile").fetch("id")
  raise "Invalid profile ID" unless /\A[a-z][a-z0-9_]*\z/.match?(profile_id)
  report = FileAcceptanceReport.new(run_id: run_id, profile_id: profile_id, target_app: target_app, directory: reports)

  context "file contract #{profile_id}" do
    include FileAcceptanceHTTP

    after(:each) do |example|
      report.record(example.metadata.fetch(:audit_case), example, @audit_status, http_verified: !!@http_verified)
    end
    after(:context) { report.write(telemetry: telemetry) }

    loader.cases.each do |item|
      it "#{item['id']} / #{item['variant']} #{item['title']}", audit_case: item do
        gates = item["tags"] & %w[scale isolated destructive av]
        skip "Disabled #{(gates - enable).join(', ')}" unless (gates - enable).empty?
        skip "Generate with --scale" if gates.include?("scale") && !loader.manifest["scale"]

        fixture = item["fixture"]
        checks = item["expect"]
        path = loader.path_for(fixture)
        auth = auth_headers.respond_to?(:call) ? instance_exec(&auth_headers) : auth_headers
        trace = SecureRandom.hex(16)
        keys = FileAcceptanceLoader::CONFIG.fetch("headers")
        headers = auth.merge(keys["run_id"] => run_id, keys["case_id"] => item["id"],
                             "traceparent" => "00-#{trace}-#{SecureRandom.hex(8)}-01")
        data = { item: item, path: path, headers: headers, loader: loader }
        operation = item["operation"]
        next check_operation(data, drive, error_bucket) unless %w[upload batch].include?(operation)

        paths = operation == "batch" ? loader.batch_paths(fixture, checks.fetch("batch_count")) : [path]
        files = audit_files(fixture, paths)
        post endpoint, params: { param => operation == "batch" ? files : files.first }, headers: headers
        uploaded = response
        check_http(uploaded, checks)
        accepted = (200..299).cover?(uploaded.status)
        decision = checks["decision"]
        expect(accepted).to eq(decision == "accept") unless decision == "accept_or_clean_reject"
        required = {}
        if accepted
          skip "No download binding" unless download
          url = instance_exec(uploaded, &download)
          get_headers = headers.merge("traceparent" => "00-#{trace}-#{SecureRandom.hex(8)}-01")
          downloaded = fetch_audit_download(url, get_headers, checks, cdn_hosts, external_get)
          check_download(downloaded, fixture, path, checks, loader.policy.fetch("download_disposition"))
          outputs = %w[normalize_orientation strip_gps_exif preserve_alpha stored_filename_utf8_valid preserve_extension]
          outputs -= %w[stored_filename_utf8_valid preserve_extension] if checks["max_stored_filename_bytes"]
          required.merge!(checks.slice(*outputs).select { |_, v| v })
        else
          expect(FileAcceptanceHTTP::REJECTIONS).to include(uploaded.status)
          expect(uploaded.body.strip).not_to be_empty
          if error_bucket && checks["expected_error_bucket"]
            expect(error_bucket.call(uploaded)).to eq(checks.fetch("expected_error_bucket"))
          end
          required["storage_object_created"] = false
        end
        @http_verified = true
        required.merge!(checks.slice("require_scan_evidence", "bounded_processing", "measure_rss").select { |_, v| v })
        required["no_orphans"] = true
        observed = observe ? instance_exec(data.merge(upload: uploaded, download: downloaded), &observe) : {}
        check_evidence(observed, required)
        if accepted && checks["max_stored_filename_bytes"]
          check_filename(observed, fixture, checks.fetch("max_stored_filename_bytes"))
        end
      end
    end
  end
end
