# frozen_string_literal: true

require "digest"
require "json"
require "tomlrb"

# One logical attachment per trace. The first edge from each state leads to cleanup.
class FileSequence
  CATALOG = File.expand_path("../sequences/lifecycle.toml", __dir__)
  EDGES = {
    "empty" => { "start" => "pending" },
    "pending" => { "transfer" => "uploaded", "interrupt" => "interrupted" },
    "interrupted" => { "resume" => "pending" },
    "uploaded" => { "confirm" => "confirmed" },
    "confirmed" => { "download" => "active", "confirm_again" => "confirmed" },
    "active" => { "delete" => "deleted", "replace" => "changed", "rename" => "changed",
                  "cross_tenant" => "active", "download" => "active" },
    "changed" => { "download" => "active", "cross_tenant" => "changed" },
    "deleted" => { "check_deleted" => "done" }
  }.freeze

  def self.advance(state, op, private_file)
    target = EDGES.dig(state, op)
    raise "Invalid step #{state} -> #{op}" unless target && (private_file || op != "cross_tenant")

    target
  end

  def self.validate!(catalog, refs)
    raise "Unknown sequence catalog key" unless (catalog.keys - %w[pairs sequence]).empty?

    pairs = catalog.fetch("pairs")
    raise "Expected fixture pairs" unless pairs.is_a?(Array) && !pairs.empty?
    pairs.each do |pair|
      raise "Invalid fixture pair" unless pair.is_a?(Array) && pair.uniq.size == 2 && pair.size == 2
      raise "Unknown fixture reference in #{pair}" unless (pair - refs).empty?
    end
    rows = catalog.fetch("sequence")
    raise "Expected sequences" unless rows.is_a?(Array) && !rows.empty?
    ids = rows.map do |row|
      raise "Unknown sequence key" unless (row.keys - %w[id title private_only operations]).empty?

      id = row.fetch("id")
      raise "Invalid sequence ID" unless /\ASEQ-\d{3}\z/.match?(id)
      raise "#{id}: invalid title" unless row["title"].is_a?(String) && !row["title"].strip.empty?
      private_file = row.fetch("private_only", false)
      raise "#{id}: invalid private_only" unless [true, false].include?(private_file)
      ops = row.fetch("operations")
      raise "#{id}: invalid operations" unless ops.is_a?(Array) && ops.size <= 256
      state = ops.reduce("empty") { |s, op| advance(s, op, private_file) }
      raise "#{id}: missing final cleanup check" unless state == "done"
      id
    end
    raise "Duplicate sequence ID" unless ids.uniq == ids
  end

  def initialize(loader, catalog: Tomlrb.load_file(CATALOG))
    @loader = loader
    @private = loader.profile.dig("profile", "visibility") == "private"
    @rows = catalog.fetch("sequence")
    pairs = catalog.fetch("pairs")
    ids = pairs.flatten.map { |ref| ref.split("/").first }.uniq
    items = loader.cases(only: ids).to_h { |item| ["#{item['id']}/#{item['variant']}", item] }
    @inputs = pairs.lazy.map do |pair|
      inputs = pair.map { |ref| bind(ref, items[ref]) }
      next if inputs.include?(nil)
      next unless inputs.first.dig("fixture", "declared_mime") == inputs.last.dig("fixture", "declared_mime")

      inputs if inputs.map { |input| input["sha256"] }.uniq.size == 2
    end.find { |pair| pair }
    raise "No distinct allowed fixture pair for this profile" unless @inputs
  end

  def plan(scenario: nil, seed: nil, steps: 12)
    raise "Choose one scenario or seed" unless [scenario, seed].compact.one?
    if scenario
      row = @rows.find { |item| item["id"] == scenario }
      raise "Unknown scenario" unless row
      raise "Private profile required" if row["private_only"] && !@private
      ops = row.fetch("operations")
    else
      ops = generate(seed, steps)
    end
    trace = { "profile" => @loader.profile.dig("profile", "id"), "scenario" => scenario,
              "seed" => seed, "steps" => seed && steps, "inputs" => @inputs,
              "operations" => operations(ops) }.compact
    trace.merge("plan_id" => Digest::SHA256.hexdigest(JSON.generate([@loader.profile, trace])))
  end

  private

  def bind(ref, item)
    return unless item && item.dig("expect", "decision") == "accept"
    return unless item["operation"] == "purge" || item.dig("expect", "byte_fidelity_sha256")

    fixture = item.fetch("fixture")
    return unless @loader.allowed?(fixture)
    return if fixture["upload_filename"].bytesize > @loader.policy.fetch("max_filename_bytes")

    path = @loader.path_for(fixture)
    return if File.size(path) > @loader.policy.fetch("max_file_bytes")

    { "ref" => ref, "fixture" => fixture, "sha256" => Digest::SHA256.file(path).hexdigest }
  end

  def generate(seed, steps)
    raise "Use a nonnegative 32-bit seed" unless seed.is_a?(Integer) && seed.between?(0, 0xffffffff)
    raise "Use 1..128 choices" unless steps.is_a?(Integer) && steps.between?(1, 128)

    state = "empty"
    ops = []
    until state == "done"
      options = EDGES.fetch(state).keys
      options.delete("cross_tenant") unless @private
      options.delete("delete") if ops.size < steps
      index = ops.size < steps ? Digest::SHA256.hexdigest("#{seed}/#{ops.size}").to_i(16) % options.size : 0
      ops << options.fetch(index)
      state = self.class.advance(state, ops.last, @private)
    end
    ops
  end

  def operations(ops)
    state = "empty"
    current = 0
    renames = 0
    rows = ops.map.with_index(1) do |op, index|
      state = self.class.advance(state, op, @private)
      current = 1 - current if op == "replace"
      row = { "index" => index, "op" => op }
      row["input"] = current if %w[start transfer replace].include?(op)
      if op == "rename"
        renames += 1
        ext = File.extname(@inputs[current].dig("fixture", "upload_filename"))
        row["name"] = "r#{renames}#{ext}"
        raise "Rename exceeds profile limit" if row["name"].bytesize > @loader.policy.fetch("max_filename_bytes")
      end
      row["expect"] = expectations(op, state, current, row)
      row
    end
    raise "Incomplete sequence" unless state == "done"

    rows
  end

  def expectations(op, state, current, row)
    active = %w[confirmed active changed].include?(state)
    checks = { "active_count" => active ? 1 : 0, "clean_response" => true }
    checks["http_status"] = "2xx" unless op == "interrupt"
    case op
    when "interrupt"
      checks["interrupted"] = true
    when "confirm", "replace"
      checks["scan_clean"] = true if @loader.policy.fetch("require_antivirus")
    when "confirm_again"
      checks["same_attachment"] = true
    when "download"
      checks.merge!("http_status" => 200, "sha256" => @inputs[current]["sha256"])
    when "rename"
      checks["display_name"] = row.fetch("name")
    when "cross_tenant"
      checks.merge!("http_status" => [401, 403, 404], "content_exposed" => false)
    when "check_deleted"
      checks.merge!("http_status" => 404, "storage_status" => 404, "orphans" => 0, "dangling" => 0,
                    "purge_ms" => { "max" => 1000 * @loader.policy.fetch("purge_sla_seconds") })
    end
    checks["premature_access"] = false if %w[pending uploaded interrupted].include?(state)
    checks
  end
end
