# File Handling Acceptance Specification & Audit Kit

[Version 0.2.0](docs/releases/0.2.0.md) · schema 1.0 · Ruby 3.2+ · [MIT](LICENSE)

Use the same inputs and evidence rules before and after a storage migration. The 48 catalog IDs cover formats, filenames, spoofing, corruption, size and lifecycle. Variants exercise individual filenames and payloads. An endpoint profile supplies the limits and permissions. For example, a valid PDF should pass a receipt endpoint and fail an avatar endpoint.

## Product decisions

[Як ми працюємо з файлами](docs/files/README.md) is a Ukrainian walkthrough for product, support and engineering. Follow a receipt from a mobile upload through validation, access, retention and export. The [product catalog](docs/files/catalog.md) links three example uses to the existing profiles, error messages and representative cases.

Edit [file slots](config/file_slots.toml) and [error mappings](config/file_errors.toml), then run `bin/file-catalog --write` and review the diff. Run `bin/file-catalog --check` to catch stale tables, unknown references and ambiguous error mappings. These examples document proposed product decisions. They do not change the host application or its retention settings.

To keep real business decisions private, vendor the kit in your app and set `FILE_KIT_PROJECT` to a directory containing your own `config/file_slots.toml`, `config/file_errors.toml` and `profiles/*.toml`. The catalog command reads the shared cases from the kit and writes the product table under that directory. Supply the absolute profile path to the Rails loader. The kit checker validates the bundled reference files.

```sh
FILE_KIT_PROJECT="$PWD/product" bin/file-catalog --write
FILE_KIT_PROJECT="$PWD/product" bin/file-catalog --check
```

## Quick start

Run in a disposable test checkout. The generator writes a standard antivirus test file to the ignored output directory. A scanner may quarantine it. Keep protection enabled and record absent evidence.

```sh
bundle install
bin/generate-fixtures
bundle exec bin/validate-kit
```

These commands prepare and validate the kit. No network requests are sent to an application. For the optional regression suite, run `BUNDLE_WITH=development bundle install` and `BUNDLE_WITH=development bundle exec rspec`.

| Endpoint profile | Accepted formats | Materialization command |
| --- | --- | --- |
| `public_image` | JPEG, PNG, WebP | `bin/generate-fixtures --max-bytes=5242880` |
| `private_document` | JPEG, PNG, WebP, PDF | `bin/generate-fixtures --max-bytes=10485760` |
| `bulk_import` | CSV, ZIP | `bin/generate-fixtures --max-bytes=52428800 --format=csv` |

Regenerate between profiles. The fast default writes 31 artifacts including three 5 MiB boundaries. Add `--scale` for 5 MiB and 50 MiB payloads and 100 distinct small batch members (133 artifacts in total). A 100 x 5 MiB run reuses `load_5` with distinct request IDs. The manifest maps each generator key to a relative path, byte count and SHA-256. Long upload names are metadata and never filesystem paths.

## Test sequences of operations

Keep the fixed catalog as a baseline. A second, optional check explores how one attachment behaves across retries, renames, replacements and deletion. Generate the default fixtures above, then print a fixed example or a repeatable plan.

```sh
bundle exec bin/file-sequence --profile profiles/public_image.toml --scenario SEQ-001
bundle exec bin/file-sequence --profile profiles/public_image.toml --seed 42 --steps 16
```

Both commands work offline. To check a real endpoint, collect observations with a disposable test client and pass `--evidence PATH`. [Sequence guide](docs/files/sequences.md) covers the contract, replay and how to turn a failure into a regression test. [Research and roadmap](docs/files/research.md) links engineering reports to follow-up tests.

## Repository map

| Location | Purpose |
| --- | --- |
| [CONTRACT.md](CONTRACT.md) | Six-step agent playbook, required evidence, metrics and reporting |
| [kit.toml](kit.toml) | Version, output path and request correlation fields |
| [cases](cases) | Shared inputs and invariant checks. Each variant replaces the full fixture. |
| [sequences](sequences) | Fixed operation sequences and input pairs from the golden catalog |
| [profiles](profiles) | Edit a copy for each endpoint, including telemetry budgets |
| [fixtures](fixtures) | Tiny inert samples and a standard-library generator |
| [schema](schema) | JSON Schema for a parsed case, a profile and an audit report |
| [telemetry](telemetry) | Correlation tags and three load scenarios |
| [examples/rails-rspec](examples/rails-rspec) | Request specs, resolver, report writer and optional Rack middleware |
| [spec](spec) | Kit regression tests |

## Run an audit

Give an agent the following instruction along with the target repository and isolated environment.

> Follow CONTRACT.md. Inventory endpoints, bind separate profiles, materialize matching fixtures and test the observable contract. Report unavailable evidence as blocked. Produce JSON and Markdown for every endpoint and identify the highest severity failures. Use only test tenants and isolated storage.

For Rails 7+, use the [RSpec integration](examples/rails-rspec/README.md). Supply auth, the multipart parameter, a download path and independent storage observations. Bind lifecycle operations to your public API. The reference runner writes both report formats under `reports/`. Other frameworks can consume the same TOML and manifest directly.

Set `FILE_AUDIT=1` only in an isolated environment to correlate spans and errors by `audit_run_id` and `audit_case_id`. The client sends a W3C `traceparent`. Existing instrumentation extracts it. Check worker traces and error dashboards before declaring success. Missing telemetry stays unverified.
