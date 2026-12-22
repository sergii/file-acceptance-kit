# File audit playbook

Run against an authorized, disposable target. Never run destructive, load, antivirus or resource-exhaustion cases against production. The reference request specs are test-only. Use a separately bound HTTP client for isolated staging. Do not render active fixtures in a browser or expand untrusted content on an operator workstation.

## 1. Discover endpoints and establish the baseline

Read routes, forms, API definitions, direct-upload handlers, workers, processing rules, storage lifecycles and access controls. A starting search is `git grep -nEi 'multipart|direct.upload|has_(one|many)_attached|mount_uploader|shrine|multer|presign|purge'`. Include mobile/API upload paths which bypass the web client.

Inventory each write route, method, multipart field, parent prerequisites, tenant/role, completion signal, download/preview routes, rename, replace and delete operations. Map it to a profile and identify the owners of cleanup, AV and telemetry. Record the target revision, test clock, limits at both proxy and app, and any expected transformations.

Create two isolated tenants and an anonymous client. Use synthetic data and a dedicated storage prefix. Capture the active attachment inventory through an authorized application export, plus an independent object listing. Keep a mapping of originals, derivatives and pending objects. Avoid private model names and internal database columns in assertions.

## 2. Bind policy and compute outcomes

Copy the closest profile and set a unique `profile.id` per endpoint. Confirm the declared limits and budgets with the endpoint owner. Keep the catalog fixed between compared runs. Validate with `bundle exec bin/validate-kit`. For another runtime, validate each parsed `case` element and each parsed profile against the matching Draft 2020-12 schema.

Expand the primary fixture as variant 1, followed by complete alternative fixtures in source order. Report by (profile, case ID, variant). The AV case selects a single applicable carrier when scanning is required. For SCALE select the materialized format. Exclude private access checks on public profiles and lifecycle inputs that cannot establish a valid starting object. Disclose exclusions separately. Missing drivers or credentials for applicable cases are blocked.

1. Universal rejection wins, including mislabeled bytes, dangerous names and damaged files. The declared MIME is a request input. Evaluate actual type and decodability independently on the server.
2. For otherwise valid uploads, intersect allowed MIME and case-insensitive extension, then enforce UTF-8 byte length and inclusive file size. For `truncate`, validate the actual stored name, UTF-8 byte limit and preserved extension. Under `reject` expect a clean refusal. Extensionless and protected PDF inputs need the corresponding explicit opt-in. Count batch parts against the endpoint limit. A clean rejection has an actionable message and no server details.
3. With required antivirus, rejection or isolated quarantine requires scanner evidence. Choose the first allowed carrier (PDF attachment, ZIP member, or plain CSV candidate). Require a positive test-signature finding correlated to this upload. A MIME or embedded-file rejection alone cannot establish scanner coverage. Record an untested scanner as blocked. Quarantine must be unreachable by clients and independently tracked until cleanup. The reference adapter expects synchronous rejection. Bind a status poll for asynchronous quarantine.
4. For sanitized images verify the exported image decodes, GPS and sensitive metadata are gone, and orientation 6 yields upright 8 x 16 output before resizing. Preserve transparency. Compare SHA-256 for unchanged originals. For other transforms explicitly declare derivative size, fit/crop, aspect ratio and MIME. Do not silently disable a failed integrity check.
5. A rename changing JPG to PNG must be refused under `preserve_extension`. Under `display_only` the display name changes while bytes and served MIME stay JPEG. Under `reencode` require a decodable PNG and corresponding serving headers.
6. Only a rule explicitly allowing `accept_or_clean_reject` can pass either branch. Always require the full evidence for the branch taken.

Reference RSS budgets of 64 MiB for images and 128 MiB for documents and imports are starting assumptions. Calibrate them per process against measured workloads and record the idle baseline. Compare memory growth with input size even below the budget. Bulk import accepts CSV and ZIP. Add OOXML-specific structural checks and an explicit MIME/extension policy before admitting XLSX. Shared ZIP magic alone proves nothing about the contents.

## 3. Materialize independently

Read `policy.max_file_bytes` and use `bin/generate-fixtures --max-bytes=N`. Choose `--format=csv` for CSV-only size probes. PNG is the default. The generator supports limits from 82 bytes for PNG or 11 bytes for CSV to 100 MiB to bound local allocations. It emits decodable files at N-1, N and N+1. Use one checkout per concurrent profile. Verify manifest sizes and hashes before transfer. Send `upload_filename` as multipart metadata, never as a local path.

Use `--scale` only for approved capacity tests. Keep `.generated/` out of source control and public web roots. The password for the blank encrypted PDF is `fixture`. The dimension case is a small PNG claiming 65,000 x 65,000 pixels. Inspect its header only. The ratio archive contains one 1 MiB entry. Run both in a disposable worker with enforced CPU, time, memory and output limits. Configure a test ratio threshold below its measured ratio or mark the limit unverified. Do not weaken antivirus controls.

## 4. Execute the contract

Use one run ID, the stable case ID and a unique request span ID. Record the input hash, variant, sanitized status, elapsed time and observation window. Test a known-good upload first. Exercise the multipart route directly. Reject unexpected redirects, auth failures on validation tests, stack traces, SQL errors, internal paths, timeouts and all 5xx. A queued upload needs a terminal status before the download check. Verify successful retrieval and `nosniff` with a safe disposition on originals and previews. For public endpoints repeat anonymously.

| Operation | Required observation |
| --- | --- |
| Collision | Upload the primary and second generator under the same name. Both URLs retain their own hashes. |
| Replace | Verify the new hash, invalidate stale access and account for old objects by the cleanup deadline. |
| Invalid parent | Omit a required parent attribute. Reconcile the before/after inventories and active references after rollback. |
| Private access | Prove owner access first. Use a fresh session without auth, then tenant B credentials, then replay a once-valid URL after expiry. Each denial is 401, 403 or 404 with no content or usable redirect. |
| Hard delete | Capture app and storage/CDN URLs first. Poll both for 404 within `purge_sla_seconds`. Record elapsed time and clean up all test objects. |
| Batch and concurrency | Send max + 1 distinct parts in one request for the count gate. Separately run independent connections at 10, 50 and 100 with bounded timeouts and separate sessions. |
| Interrupt | Close the client stream halfway. Wait for multipart cleanup, reconcile both inventories, verify a usable retry and check the UI. A disconnected client may have no HTTP status. |

Use browser checks for progress, cancellation, actionable copy and retry. Rack mocks can buffer entire requests. Measure production-like memory and streaming only from a separate client observing a dedicated server. Missing evidence cannot pass. Reconcile references after each rejected operation and at teardown. Preserve no customer data or signed links.

### Optional stateful checks

For endpoints supporting staged uploads, run the [sequence contract](docs/files/sequences.md) after the baseline. In a fresh isolated scope per trace, start with SEQ-001 and SEQ-002. Include SEQ-003 for private endpoints. Sample seeds 0 through 9 at 16 steps as an initial exploration budget. Keep the seed, plan, application and kit revisions, profile and first failing step. Always reconcile test objects in teardown, even after a stopped trace. Promote reproducible defects to fixed sequences.

Report sequence results separately as plan IDs and pass/fail/blocked totals. The audit JSON schema and case pass rate cover the original catalog only. Never count a generated plan or a synthetic run as application evidence.

## 5. Correlate telemetry and calculate metrics

Use [telemetry/assertions.toml](telemetry/assertions.toml). Filter Sentry, AppSignal and OpenTelemetry by the run ID, then case and trace. An authorized MCP connector or a read-only export works. Propagate audit tags to jobs, wait for the queue and ingestion lag, and check dropped spans, retries, OOM restarts, subprocess exits and repeated queries. Compare query counts per file at equal concurrency. Record sampling and unavailable signals. A missing worker span is inconclusive unless instrumentation is known complete.

Measure each workload independently. Use repeated runs for p95 and disclose sample counts. Expected over-limit rejections measure admission control only. Separate them from successful processing. For 100 x 5 MiB send 100 independent uploads with at most 10 in flight.

| Metric | Calculation and target |
| --- | --- |
| Byte fidelity | Equal SHA-256 / unchanged downloads, 100% |
| Validation accuracy | Correct decisions / verified inputs, 100% on security and boundaries |
| Derivative fidelity | Decodable, correct geometry, orientation and MIME / expected outputs, 100% |
| Orphan rate | Unreferenced objects / listed objects, below 0.1% and zero after cleanup. No new test orphans. |
| Dangling rate | Unfetchable active references / active references, zero |
| Purge SLA | Time until both layers return 404, under 24 h by default or immediate for compliance |
| Spoof and malware blocking | Blocked / tested unsafe inputs, 100% with AV evidence when required |
| Unauthorized leakage | Successful unauthorized reads, redirects or exposed content, zero |
| Metadata leakage | Sanitized outputs retaining sensitive tags / inspected outputs, zero |
| Safe headers | Compliant downloads and previews / inspected responses, 100% |
| Peak memory | Per-worker peak RSS minus idle RSS, within profile budget and ideally below twice the streaming chunk size |
| TTFB and errors | p95 first-byte and total HTTP time per scenario against budget, zero 5xx |
| Processing | Time from upload completion to ready, under 5 s for small synchronous work or 30 s async. Check queue latency separately. |
| Interrupt recovery | Clean aborts with usable retry / interruptions, 100% |
| Error hygiene | Actionable, leak-free responses / rejected inputs, 100% |

## 6. Deliver and reconcile

Write JSON matching [audit_report.schema.json](schema/audit_report.schema.json) and a Markdown executive summary. The Rails writer produces both. Per-row `http_verified` and summary `http_verified_count` record successful HTTP checks independently of evidence for storage or processing. A blocked case remains blocked even after all HTTP checks pass. Counts are per expanded input, severity counts cover all reported rows, and pass rate is pass / (pass + fail) or null with no verified cases. List excluded and filtered inputs. Use unavailable for any metric with a zero denominator. Never present partial coverage as a complete pass.

Add the target revision, profile changes, fixture manifest digest, coverage, top risks ordered by severity, failing IDs, measured budgets, owner and proposed remediation to the executive review. Attach only sanitized telemetry IDs and peak RSS delta. Validate the report against its schema. Fail the release gate on confirmed critical defects or missing mandatory evidence even if the test runner exits zero for pending examples. Re-run unchanged cases and profiles after the fix and compare equivalent workloads.
