# frozen_string_literal: true

require_relative "../examples/rails-rspec/file_acceptance_shared_examples"

RSpec.describe FileAcceptanceHTTP do
  include FileAcceptanceHTTP

  let(:fixture) { { "declared_mime" => "image/jpeg", "upload_filename" => "test.jpg" } }
  let(:headers) { { "X-Content-Type-Options" => "nosniff" } }
  let(:reply) { double(status: 200, headers: headers, media_type: "image/jpeg", body: "jpeg") }
  let(:failure) { RSpec::Expectations::ExpectationNotMetError }

  it "permits inline or missing disposition only for the approved raster policy" do
    check_download(reply, fixture, nil, {}, "inline_safe")
    expect { check_download(reply, fixture, nil, {}, "attachment") }.to raise_error(failure)
    headers["Content-Disposition"] = "inline"
    check_download(reply, fixture, nil, {}, "inline_safe")
    expect { check_download(reply, fixture, nil, {}, "attachment") }.to raise_error(failure)
    headers["Content-Disposition"] = "attachment"
    check_download(reply, fixture, nil, {}, "attachment")
    headers.delete("X-Content-Type-Options")
    expect { check_download(reply, fixture, nil, {}, "inline_safe") }.to raise_error(failure)
  end

  it "requires an explicit disposition on PDFs and forbids inline CSV" do
    %w[application/pdf text/csv].each do |mime|
      allow(reply).to receive(:media_type).and_return(mime)
      fixture["declared_mime"] = mime
      headers.delete("Content-Disposition")
      expect { check_download(reply, fixture, nil, {}, "inline_safe") }.to raise_error(failure)
      headers["Content-Disposition"] = "inline"
      if mime == "application/pdf"
        check_download(reply, fixture, nil, {}, "inline_safe")
      else
        expect { check_download(reply, fixture, nil, {}, "inline_safe") }.to raise_error(failure)
      end
    end
  end

  it "reports a failing download after a successful upload" do
    check_http(double(status: 201, body: "{}"), {})
    expect { check_http(double(status: 500), {}) }.to raise_error(failure)
    expect(@audit_status).to eq(500)
  end

  it "checks the actual shortened UTF-8 filename, byte budget and extension" do
    f = { "upload_filename" => "report.pdf" }
    check_filename({ "stored_filename" => "ї" * 98 + ".pdf" }, f, 200)
    ["ї" * 99 + ".pdf", "bad\xff.pdf".b, "report.exe"].each do |bad|
      expect { check_filename({ "stored_filename" => bad }, f, 200) }.to raise_error(failure)
    end
  end

  it "lets an isolated callback fetch a trusted HTTPS destination without Rails headers" do
    url = "https://cdn.example.test/object?signature=test"
    client = ->(uri) { expect(uri.to_s).to eq(url); reply }
    expect(fetch_audit_download(url, {}, {}, ["cdn.example.test"], client)).to eq(reply)
    allow(self).to receive(:get)
    allow(self).to receive(:response).and_return(double(status: 302, headers: { "Location" => url }, body: ""))
    auth = { "Authorization" => "local" }
    expect(fetch_audit_download("/file", auth, {}, ["cdn.example.test"], client)).to eq(reply)
    expect(self).to have_received(:get).once.with("/file", headers: auth)
  end

  it "blocks untrusted redirects and credentials before invoking the external callback" do
    %w[//cdn.test/file http://cdn.test/file https://cdn.test.other/file
       https://user@cdn.test/file https://cdn.test:8443/file].each do |url|
      expect { fetch_audit_download(url, {}, {}, ["cdn.test"], ->(_) { raise "called" }) }
        .to raise_error("Untrusted download destination")
    end
  end
end
