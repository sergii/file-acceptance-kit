# frozen_string_literal: true

require "rack/test"
require "securerandom"
require_relative "file_acceptance_loader"
require_relative "file_acceptance_report"

module FileAcceptanceHTTP
  LEAK = %r{Traceback \(most recent|\.rb:\d+:in |/var/www/|/home/[^/]+/|/app/(?:models|controllers)/|SQLSTATE|ActiveRecord::|Errno::|Encoding::CompatibilityError|<pre[^>]*>.*backtrace}im
  REJECTIONS = [400, 413, 415, 422].freeze

  def check_http(reply, checks)
    @audit_status ||= reply.status
    expect(reply.status).to be < 500
    return if reply.status == 200 && reply.media_type.to_s.match?(%r{\A(?:image/|application/(?:pdf|zip))})

    body = reply.body.b
    expect(body).not_to match(LEAK)
    Array(checks["must_not_raise"]).each { |error| expect(body).not_to include(error) }
  end

  def check_download(reply, fixture, path, checks)
    check_http(reply, checks)
    expect(reply.status).to eq(200)
    expect(reply.media_type).to eq(fixture["declared_mime"])
    expect(reply.headers["X-Content-Type-Options"]).to eq("nosniff")
    disposition = reply.headers["Content-Disposition"].to_s
    expect(disposition).to match(/\Aattachment(?:\s*;|\z)/i)
    expect(disposition).not_to match(/[\r\n\x00]|(?:\.\.[\\\/])/)
    if checks["byte_fidelity_sha256"]
      expect(Digest::SHA256.hexdigest(reply.body.b)).to eq(Digest::SHA256.file(path).hexdigest)
    end
    if checks["strip_gps_exif"]
      expect(reply.body.b).to start_with("\xff\xd8".b)
      expect(reply.body.b).not_to include("Exif\0\0".b)
    end
  end

  def audit_files(fixture, path, count)
    Array.new(count) do |i|
      name = fixture.fetch("upload_filename")
      name = "#{i + 1}-#{name}" if count > 1
      # Never pass the upload name to Tempfile or the filesystem.
      Rack::Test::UploadedFile.new(StringIO.new(File.binread(path)), fixture.fetch("declared_mime"), true,
                                   original_filename: name)
    end
  end

  def check_operation(data, driver)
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
    required = checks.except("never_http_5xx", "no_stacktrace_leak", "allowed_http_statuses")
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
    telemetry: nil, run_id: ENV.fetch("AUDIT_RUN_ID") { SecureRandom.uuid }|

  environment = defined?(Rails) && Rails.respond_to?(:env) ? Rails.env.to_s : ENV["RACK_ENV"]
  raise "Use isolated Rails tests only" unless environment == "test"
  raise "Invalid run ID" unless /\A[A-Za-z0-9_-]{1,64}\z/.match?(run_id)
  loader = FileAcceptanceLoader.new(profile_path)
  profile_id = loader.profile.fetch("profile").fetch("id")
  raise "Invalid profile ID" unless /\A[a-z][a-z0-9_]*\z/.match?(profile_id)
  report = FileAcceptanceReport.new(run_id: run_id, profile_id: profile_id, target_app: target_app, directory: reports)

  context "file contract #{profile_id}" do
    include FileAcceptanceHTTP

    after(:each) { |example| report.record(example.metadata.fetch(:audit_case), example, @audit_status) }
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
        next check_operation(data, drive) unless %w[upload batch].include?(operation)

        files = audit_files(fixture, path, checks.fetch("batch_count", 1))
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
          # Keep credentials inside the Rails test session.
          raise "Expected a local download path" unless %r{\A/(?![/\\])}.match?(url)
          get url, headers: headers.merge("traceparent" => "00-#{trace}-#{SecureRandom.hex(8)}-01")
          check_download(response, fixture, path, checks)
          outputs = %w[normalize_orientation preserve_alpha stored_filename_utf8_valid preserve_extension]
          required.merge!(checks.slice(*outputs).select { |_, v| v })
        else
          expect(FileAcceptanceHTTP::REJECTIONS).to include(uploaded.status)
          expect(uploaded.body.strip).not_to be_empty
          required["storage_object_created"] = false
        end
        required.merge!(checks.slice("require_scan_evidence", "bounded_processing", "measure_rss").select { |_, v| v })
        required["no_orphans"] = true
        observed = observe ? instance_exec(data.merge(upload: uploaded, download: (response if accepted)), &observe) : {}
        check_evidence(observed, required)
      end
    end
  end
end
