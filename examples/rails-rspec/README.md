# Rails 7+ request specs

Keep this repository intact, for example at `spec/support/file-acceptance-kit`. Exclude it from any recursive support-file auto-loader. Add `tomlrb` and `rack-test` 2.x to the app test bundle alongside `rspec-rails`. Generate from the kit directory for the chosen profile before booting RSpec. Run one profile per invocation.

```ruby
# spec/requests/receipts_spec.rb
require "rails_helper"
require_relative "../support/file-acceptance-kit/examples/rails-rspec/file_acceptance_shared_examples"

RSpec.describe "Receipt attachments", type: :request do
  include_examples "file acceptance contract",
    endpoint: "/api/receipts/attachments",
    param: :attachment,
    profile_path: "profiles/private_document.toml",
    target_app: "receipts-test",
    auth_headers: -> { { "Authorization" => "Bearer #{test_token}" } },
    download: ->(upload) { JSON.parse(upload.body).fetch("download_path") },
    observe: ->(data) { audit_observations(data) },
    drive: ->(data) { run_attachment_operation(data) }
end
```

Replace the endpoint, token helper and two app-specific methods. The latter two bindings are optional for a first HTTP-only run. Omit them to see missing evidence as pending examples. Supply an absolute profile path or a path relative to the kit root. The reference uses POST, a single top-level file field (array for batches), 2xx on success, and 400/413/415/422 with a nonempty body on validation errors. Customize nested parameters, rejection vocabulary and asynchronous polling at the adapter boundary. A successful download must be a local path, return 200, the expected media type, `nosniff` and an attachment disposition. Use a separate credential-free session for explicitly trusted CDN URLs.

## Evidence bindings

The callbacks execute in the example context. Each receives a hash with symbol keys `:item`, `:path`, `:headers` and `:loader`. Catalog and policy keys are strings. Preserve the run and case headers on subsequent calls and generate a new span ID per request. Never forward authorization to another origin.

- `observe` also receives `:upload` and `:download` (nil for rejections). Return a hash of measured facts, with string keys. Always include `no_orphans` from a before/after inventory reconciliation including dangling references. For rejected inputs supply `storage_object_created` from the independent object log. For relevant outputs supply `preserve_alpha`, `normalize_orientation`, `stored_filename_utf8_valid` and `preserve_extension`. Use an independent decoder and inspect all exported derivatives. Include `bounded_processing`, `measure_rss` and `require_scan_evidence` only when the budget or scan assertion was actually verified. A false result fails. An absent key blocks.
- `drive` handles `rename`, `collision`, `replace`, `invalid_parent`, `anonymous`, `cross_tenant`, `expired_url`, `purge`, `concurrent` and `interrupt`. Set up the attachment with a valid owner, validate intermediate responses, and return `{ response: reply, observed: facts }`. Use the action response for purge, and include both post-delete statuses in facts. Only an interrupted connection can return nil for the response. Supply measured `decision` and domain checks named under `item["expect"]`. The shared group checks response hygiene and allowed statuses. Call `skip "Missing ... "` for unavailable operations. Never return the expected hash as evidence.
- Resolve a second payload with `data[:loader].path_for("generator" => fixture.fetch("second_generator"))`. The collision case requires separate identities and both original hashes after the second write. Keep storage cleanup in an ensure block.

For example, a private read driver can use an owner-upload helper that returns a verified local path and then start a separate anonymous session.

```ruby
def run_attachment_operation(data)
  operation = data[:item].fetch("operation")
  skip "Missing driver for #{operation}" unless operation == "anonymous"

  path = upload_and_verify_owner_access(data)
  anonymous = ActionDispatch::Integration::Session.new(Rails.application)
  audit = data[:headers].slice("X-Audit-Run-Id", "X-Audit-Case-Id")
  anonymous.get(path, headers: audit)
  reply = anonymous.response
  denied = [401, 403, 404].include?(reply.status)
  { response: reply, observed: { "decision" => denied ? "reject" : "accept" } }
end
```

## Isolation, observability and reports

Run `bundle exec rspec spec/requests/receipts_spec.rb`. Pass `enable: %w[av isolated destructive scale]` only for the approved subsets in an isolated test environment. The default skips all four. Load and abort checks need a separate HTTP client and measured worker evidence. Network transport, concurrency and server RSS cannot be inferred from an in-process request spec.

Require `audit_correlation_middleware.rb` and add `config.middleware.use AuditCorrelationMiddleware` inside existing tracing, Sentry and AppSignal request instrumentation. Enable with `FILE_AUDIT=1` in test, development or isolated staging. Unknown or production environments disable tagging. The middleware scopes baggage and Sentry tags to one call. Configure trace extraction and worker propagation in the host. These IDs never grant authorization.

Reports default to `reports/<run_id>-<profile_id>.json` and `.md` in the host working directory. Set `AUDIT_RUN_ID` or pass `run_id:`, and use a unique value per filtered run or parallel process to avoid replacing results. Pass an optional `telemetry:` hash with `sentry_error_ids`, `otel_trace_ids` and `peak_rss_delta_bytes` or enrich the JSON after queue drain. Review blocked and skipped counts before release. RSpec can exit successfully with pending tests.
