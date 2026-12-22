# frozen_string_literal: true

# Only emit plan-controlled labels, never response bodies or observed values.
class SequenceVerifier
  def self.verify(plan, evidence)
    raise "Evidence belongs to another plan" unless evidence.fetch("plan_id") == plan.fetch("plan_id")

    rows = evidence.fetch("observations")
    steps = plan.fetch("operations")
    raise "Invalid observation list" unless rows.is_a?(Array) && rows.size <= steps.size

    failures = []
    missing = []
    steps.each_with_index do |step, i|
      row = rows[i]
      if i >= rows.size
        missing << "#{step['index']}.#{step['op']}"
        next
      end
      unless row.is_a?(Hash) && row.values_at("index", "op").eql?(step.values_at("index", "op"))
        raise "Out-of-order observation at step #{i + 1}"
      end

      checks = step.fetch("expect")
      if step["op"] == "interrupt" && !row["http_status"].nil?
        checks = checks.merge("http_status" => [400, 408, 499])
      end
      checks.each do |field, expected|
        label = "#{i + 1}.#{step['op']}.#{field}"
        if row[field].nil?
          missing << label
        elsif !matches?(expected, row[field])
          failures << label
        end
      end
    end
    status = "pass"
    status = "blocked" unless missing.empty?
    status = "fail" unless failures.empty?
    { "plan_id" => plan["plan_id"], "status" => status, "failed" => failures, "missing" => missing }
  end

  def self.matches?(expected, actual)
    case expected
    when "2xx" then actual.is_a?(Integer) && (200..299).cover?(actual)
    when Array then expected.any? { |item| item.eql?(actual) }
    when Hash then actual.is_a?(Integer) && actual.between?(0, expected.fetch("max"))
    else expected.eql?(actual)
    end
  end
end
