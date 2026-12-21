# frozen_string_literal: true

require "fileutils"
require "json"

class FileAcceptanceReport
  def initialize(run_id:, profile_id:, target_app:, directory:)
    @meta = { run_id: run_id, target_app: target_app, profile_id: profile_id }
    @directory = directory
    @results = []
  end

  def record(item, example, http_status, http_verified: false)
    skipped = example.execution_result.pending_message
    status = if example.exception
               "fail"
             elsif skipped
               skipped.start_with?("Disabled") ? "skipped" : "blocked"
             else
               "pass"
             end
    outcome = if skipped
                "unverified"
              elsif example.exception
                example.exception.class.name
              elsif http_status
                (200..299).cover?(http_status) ? "accept" : "reject"
              else
                "interrupted"
              end
    # Never copy response bodies, signed URLs or exception messages into reports.
    @results << { case_id: item["id"], variant: item["variant"], severity: item["severity"],
                  status: status, http_status: http_status, http_verified: http_verified,
                  expected: item.dig("expect", "decision"),
                  actual: outcome,
                  notes: skipped || (example.exception ? "Review the isolated test log" : "") }
  end

  def write(telemetry: nil)
    rows = @results.sort_by { |r| r.values_at(:case_id, :variant) }
    return if rows.empty?

    counts = %w[pass fail skipped blocked].to_h { |key| [key, rows.count { |r| r[:status] == key }] }
    severity = %w[critical high medium low].to_h { |key| [key, rows.count { |r| r[:severity] == key }] }
    tested = counts["pass"] + counts["fail"]
    rate = counts["pass"].fdiv(tested) if tested.positive?
    http_count = rows.count { |row| row[:http_verified] }
    summary = { by_status: counts, by_severity: severity, pass_rate: rate, http_verified_count: http_count }
    report = @meta.merge(summary: summary, results: rows, telemetry: telemetry).compact
    lines = ["# File audit for #{@meta[:target_app]}", "", "Run #{@meta[:run_id]} / #{@meta[:profile_id]}", "",
             "#{tested} of #{rows.size} inputs verified. Pass rate #{rate ? format('%.1f%%', rate * 100) : 'N/A'}.",
             "HTTP checks verified for #{http_count} inputs. Other evidence may still be missing.",
             counts.map { |key, n| "#{n} #{key}" }.join(", "), "",
             "## Failures and gaps", ""]
    rows.reject { |r| r[:status] == "pass" }.each do |r|
      lines << "- #{r[:case_id]} / #{r[:variant]} (#{r[:severity]}) #{r[:status]} - #{r[:notes]}"
    end
    FileUtils.mkdir_p(@directory)
    base = File.join(@directory, @meta.values_at(:run_id, :profile_id).join("-"))
    File.write("#{base}.json", JSON.pretty_generate(report) + "\n")
    File.write("#{base}.md", lines.join("\n") + "\n")
  end
end
