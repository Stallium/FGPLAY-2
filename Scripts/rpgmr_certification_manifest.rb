#!/usr/bin/env ruby
# frozen_string_literal: true

require "digest"
require "fileutils"
require "json"
require "pathname"
require "tmpdir"

REQUIRED_CHECKPOINTS = %w[
  title new_or_load name_entry map movement interaction menu
  battle_or_event audio save reload
].freeze
REQUIRED_SCREENSHOTS = %w[title map menu battle_or_event].freeze

def abort_usage
  warn <<~USAGE
    Usage:
      ruby Scripts/rpgmr_certification_manifest.rb manual SEED.json CHECKLIST.json MANUAL.json DIAGNOSTICS.ndjson [DIAGNOSTICS.ndjson ...]
      ruby Scripts/rpgmr_certification_manifest.rb assembly SEED.json MANUAL.json GAMEPLAY.json ASSEMBLY.json SMOKE.json SMOKE.json SMOKE.json [SMOKE.json ...]
      ruby Scripts/rpgmr_certification_manifest.rb latest-launch DIAGNOSTICS.ndjson
      ruby Scripts/rpgmr_certification_manifest.rb --self-test
  USAGE
  exit 2
end

def load_json(path)
  JSON.parse(File.read(path, encoding: "UTF-8"))
rescue Errno::ENOENT
  abort("Missing JSON: #{path}")
rescue JSON::ParserError => e
  abort("Invalid JSON #{path}: #{e.message}")
end

def relative_path(path, from_directory)
  Pathname.new(File.expand_path(path)).relative_path_from(Pathname.new(File.expand_path(from_directory))).to_s
rescue ArgumentError
  File.expand_path(path)
end

def write_json(path, value)
  FileUtils.mkdir_p(File.dirname(File.expand_path(path)))
  File.write(path, JSON.pretty_generate(value) + "\n")
end

def normalize_manual_notes(value)
  case value
  when String
    value
  when Array
    abort("Manual checklist notes array must contain only strings") unless value.all? { |note| note.is_a?(String) }
    value.join("\n")
  else
    abort("Manual checklist notes must be a string or an array of strings")
  end
end

def diagnostic_launch_ids(path)
  File.readlines(path, chomp: true).each_with_object([]) do |line, launch_ids|
    event = JSON.parse(line)
    launch_id = event["launchID"].to_s
    launch_ids << launch_id unless launch_id.empty?
  rescue JSON::ParserError
    next
  end.uniq
end

def build_manual(seed_path, checklist_path, output_path, diagnostic_paths)
  abort("At least one manual diagnostics file is required") if diagnostic_paths.empty?
  seed = load_json(seed_path)
  abort("Unsupported certification seed schema") unless seed["schemaVersion"] == 2
  source = load_json(checklist_path)
  screenshots = Array(source.fetch("screenshots"))
  output_directory = File.dirname(File.expand_path(output_path))
  input_directory = File.dirname(File.expand_path(checklist_path))

  checkpoints = Array(source.fetch("checkpoints"))
  missing_checkpoints = REQUIRED_CHECKPOINTS - checkpoints
  abort("Manual checklist missing checkpoints: #{missing_checkpoints.join(', ')}") unless missing_checkpoints.empty?
  screenshot_checkpoints = screenshots.map { |shot| shot.fetch("checkpoint") }
  missing_screenshots = REQUIRED_SCREENSHOTS - screenshot_checkpoints
  abort("Manual checklist missing screenshots: #{missing_screenshots.join(', ')}") unless missing_screenshots.empty?

  enriched = screenshots.map do |screenshot|
    declared_path = screenshot.fetch("path")
    actual_path = File.expand_path(declared_path, input_directory)
    abort("Missing screenshot: #{actual_path}") unless File.file?(actual_path)
    {
      "checkpoint" => screenshot.fetch("checkpoint"),
      "path" => relative_path(actual_path, output_directory),
      "sha256" => Digest::SHA256.file(actual_path).hexdigest,
      "launchID" => screenshot.fetch("launchID"),
      "capturedAt" => screenshot.fetch("capturedAt")
    }
  end

  declared_launch_ids = Array(source.fetch("launchIDs"))
  diagnostics = diagnostic_paths.map do |diagnostic_path|
    actual_path = File.expand_path(diagnostic_path)
    actual_path = File.expand_path(diagnostic_path, input_directory) unless File.file?(actual_path)
    abort("Missing manual diagnostics: #{actual_path}") unless File.file?(actual_path)
    launch_ids = diagnostic_launch_ids(actual_path) & declared_launch_ids
    abort("Manual diagnostics contain none of the declared launch IDs: #{actual_path}") if launch_ids.empty?
    {
      "path" => relative_path(actual_path, output_directory),
      "sha256" => Digest::SHA256.file(actual_path).hexdigest,
      "launchIDs" => launch_ids
    }
  end
  observed_launch_ids = diagnostics.flat_map { |entry| entry.fetch("launchIDs") }.uniq
  abort("Manual diagnostics do not cover every declared launch ID") unless
    observed_launch_ids.sort == declared_launch_ids.uniq.sort

  manual = {
    "schemaVersion" => 2,
    "campaignID" => seed.fetch("campaignID"),
    "campaignSeedSHA256" => Digest::SHA256.file(seed_path).hexdigest,
    "expectedFingerprint" => seed.fetch("expectedFingerprint"),
    "gameID" => source.fetch("gameID"),
    "gameTitle" => source.fetch("gameTitle"),
    "passed" => source.fetch("passed"),
    "startedAt" => source.fetch("startedAt"),
    "endedAt" => source.fetch("endedAt"),
    "gameplaySeconds" => source.fetch("gameplaySeconds"),
    "launchIDs" => source.fetch("launchIDs"),
    "checkpoints" => checkpoints,
    "screenshots" => enriched,
    "diagnostics" => diagnostics
  }
  abort("Manual checklist game differs from campaign seed") unless
    manual["gameID"].to_s.casecmp?(seed.fetch("gameID").to_s) && manual["gameTitle"] == seed.fetch("gameTitle")
  manual["notes"] = normalize_manual_notes(source["notes"]) if source.key?("notes")
  write_json(output_path, manual)
  manual
end

def build_assembly(seed_path, manual_path, gameplay_path, output_path, smoke_paths)
  abort("At least three smoke reports are required") if smoke_paths.length < 3
  seed = load_json(seed_path)
  abort("Unsupported certification seed schema") unless seed["schemaVersion"] == 2
  manual = load_json(manual_path)
  gameplay = load_json(gameplay_path)
  abort("Manual manifest belongs to another campaign") unless
    manual["schemaVersion"] == 2 &&
      manual["campaignID"] == seed["campaignID"] &&
      manual["campaignSeedSHA256"] == Digest::SHA256.file(seed_path).hexdigest &&
      manual["expectedFingerprint"] == seed["expectedFingerprint"]
  abort("Gameplay report belongs to another campaign") unless
    gameplay.dig("campaignBinding", "campaignID") == seed["campaignID"] &&
      gameplay.dig("campaignBinding", "campaignCreatedAt") == seed["createdAt"] &&
      gameplay["fingerprint"] == seed["expectedFingerprint"]
  reports = smoke_paths.map { |path| [path, load_json(path)] }
  quality_reports = reports.map(&:last).select do |report|
    report["automatedQualityComplete"] == true && report["stableGameplaySceneSeconds"].to_f >= 600
  end
  abort("No 600-second smoke report contains complete automated quality") if quality_reports.empty?

  input_latency = quality_reports.map { |report| report["inputLatencyP95Frames"] }
  abort("Quality smoke is missing inputLatencyP95Frames") if input_latency.any?(&:nil?)
  memory_growth = quality_reports.map { |report| report["sustainedMemoryGrowth"] }
  abort("Quality smoke is missing sustainedMemoryGrowth") if memory_growth.any?(&:nil?)

  output_directory = File.dirname(File.expand_path(output_path))
  smoke_artifacts = reports.map do |path, report|
    absolute_path = File.expand_path(path)
    run_directory = File.dirname(absolute_path)
    binding_path = File.join(run_directory, "binding-validation.json")
    run_seed_path = File.join(run_directory, "seed", "certification-seed.json")
    run_profile_path = File.join(run_directory, "seed", "profile-payload.json")
    [binding_path, run_seed_path, run_profile_path].each do |artifact_path|
      abort("Missing smoke binding artifact: #{artifact_path}") unless File.file?(artifact_path)
    end
    {
      "path" => relative_path(absolute_path, output_directory),
      "sha256" => Digest::SHA256.file(absolute_path).hexdigest,
      "stableGameplaySeconds" => report.fetch("stableGameplaySceneSeconds"),
      "bindingValidation" => {
        "path" => relative_path(binding_path, output_directory),
        "sha256" => Digest::SHA256.file(binding_path).hexdigest
      },
      "campaignSeed" => {
        "path" => relative_path(run_seed_path, output_directory),
        "sha256" => Digest::SHA256.file(run_seed_path).hexdigest
      },
      "profilePayload" => {
        "path" => relative_path(run_profile_path, output_directory),
        "sha256" => Digest::SHA256.file(run_profile_path).hexdigest
      }
    }
  end
  quality = {
    "framesOver33Milliseconds" => quality_reports.sum { |report| report.fetch("hitch33") },
    "framesOver50Milliseconds" => quality_reports.sum { |report| report.fetch("hitch50") },
    "framesOver100Milliseconds" => quality_reports.sum { |report| report.fetch("hitch100") },
    "inputLatencyP95Frames" => input_latency.map(&:to_f).max,
    "sustainedMemoryGrowth" => memory_growth.include?(true),
    "busyWaitRegression" => quality_reports.any? { |report| report.fetch("busyWaitRegression") }
  }

  manifest = {
    "schemaVersion" => 2,
    "gameID" => seed.fetch("gameID"),
    "gameTitle" => seed.fetch("gameTitle"),
    "expectedFingerprint" => seed.fetch("expectedFingerprint"),
    "campaignSeed" => {
      "path" => relative_path(seed_path, output_directory),
      "sha256" => Digest::SHA256.file(seed_path).hexdigest
    },
    "artifacts" => seed.fetch("artifacts"),
    "automation" => {
      "smokeReports" => smoke_artifacts,
      "gameplayReport" => {
        "path" => relative_path(gameplay_path, output_directory),
        "sha256" => Digest::SHA256.file(gameplay_path).hexdigest
      },
      "quality" => quality
    },
    "manualManifestPath" => relative_path(manual_path, output_directory)
  }
  write_json(output_path, manifest)
  manifest
end

def self_test
  Dir.mktmpdir("rpgmr-certification-manifest") do |directory|
    seed_path = File.join(directory, "seed.json")
    digest = "a" * 64
    campaign_id = "11111111-1111-4111-8111-111111111111"
    campaign_created_at = "2026-01-01T00:00:00Z"
    write_json(seed_path, {
      "schemaVersion" => 2,
      "campaignID" => campaign_id,
      "createdAt" => campaign_created_at,
      "appVersion" => "1.0",
      "appBuild" => "1",
      "gameID" => "00000000-0000-0000-0000-000000000001",
      "gameTitle" => "Fixture",
      "expectedFingerprint" => { "game" => digest, "profile" => digest, "helper" => digest, "app" => digest },
      "artifacts" => { "gameRootPath" => "/game", "profilePayloadPath" => "/profile", "helperVariantPath" => "/helper", "appBundlePath" => "/app" }
    })
    screenshots = REQUIRED_SCREENSHOTS.map do |checkpoint|
      path = File.join(directory, "#{checkpoint}.png")
      File.binwrite(path, "fixture-#{checkpoint}")
      { "checkpoint" => checkpoint, "path" => path, "launchID" => "manual-1", "capturedAt" => "2026-01-01T00:10:00Z" }
    end
    checklist_path = File.join(directory, "checklist.json")
    manual_path = File.join(directory, "manual.json")
    write_json(checklist_path, {
      "gameID" => "00000000-0000-0000-0000-000000000001", "gameTitle" => "Fixture", "passed" => true,
      "startedAt" => "2026-01-01T00:00:00Z", "endedAt" => "2026-01-01T00:20:00Z", "gameplaySeconds" => 1200,
      "launchIDs" => ["manual-1"], "checkpoints" => REQUIRED_CHECKPOINTS, "screenshots" => screenshots,
      "notes" => ["First evidence note.", "Second evidence note with Unicode: Ópalo."]
    })
    diagnostics_path = File.join(directory, "manual.ndjson")
    File.write(diagnostics_path, [
      { "launchID" => "manual-1", "timestamp" => "2026-01-01T00:00:00Z", "message" => "manual start" },
      { "launchID" => "manual-1", "timestamp" => "2026-01-01T00:20:00Z", "message" => "manual end" }
    ].map(&:to_json).join("\n") + "\n")
    manual = build_manual(seed_path, checklist_path, manual_path, [diagnostics_path])
    abort("manual hashes missing") unless manual["screenshots"].all? { |shot| shot["sha256"].match?(/\A[0-9a-f]{64}\z/) }
    abort("manual notes array was not normalized losslessly") unless
      manual["notes"] == "First evidence note.\nSecond evidence note with Unicode: Ópalo."
    abort("manual notes string was not preserved") unless normalize_manual_notes("Single note.") == "Single note."

    smokes = 3.times.map do |index|
      run_directory = File.join(directory, "run-#{index + 1}")
      run_seed_directory = File.join(run_directory, "seed")
      FileUtils.mkdir_p(run_seed_directory)
      FileUtils.cp(seed_path, File.join(run_seed_directory, "certification-seed.json"))
      File.write(File.join(run_seed_directory, "profile-payload.json"), "profile")
      write_json(File.join(run_directory, "binding-validation.json"), { "schemaVersion" => 2, "passed" => true })
      path = File.join(run_directory, "smoke-report.json")
      write_json(path, {
        "automatedQualityComplete" => true, "stableGameplaySceneSeconds" => 600,
        "inputLatencyP95Frames" => 1.5, "sustainedMemoryGrowth" => false,
        "busyWaitRegression" => false, "hitch33" => index.zero? ? 2 : 0, "hitch50" => 0, "hitch100" => 0
      })
      path
    end
    gameplay_path = File.join(directory, "gameplay-report.json")
    write_json(gameplay_path, {
      "passed" => true,
      "fingerprint" => { "game" => digest, "profile" => digest, "helper" => digest, "app" => digest },
      "campaignBinding" => { "campaignID" => campaign_id, "campaignCreatedAt" => campaign_created_at }
    })
    manifest = build_assembly(seed_path, manual_path, gameplay_path, File.join(directory, "assembly.json"), smokes)
    abort("quality aggregation failed") unless manifest.dig("automation", "quality", "framesOver33Milliseconds") == 2
    abort("gameplay hash missing") unless manifest.dig("automation", "gameplayReport", "sha256").match?(/\A[0-9a-f]{64}\z/)
  end
  puts "rpgmr_certification_manifest self-test PASS"
end

case ARGV.first
when "--self-test"
  self_test
when "manual"
  abort_usage unless ARGV.length >= 5
  build_manual(ARGV[1], ARGV[2], ARGV[3], ARGV.drop(4))
  puts "Manual manifest: #{ARGV[3]}"
when "assembly"
  abort_usage unless ARGV.length >= 8
  build_assembly(ARGV[1], ARGV[2], ARGV[3], ARGV[4], ARGV.drop(5))
  puts "Assembly manifest: #{ARGV[4]}"
when "latest-launch"
  abort_usage unless ARGV.length == 2
  launch_id = nil
  File.readlines(ARGV[1], chomp: true).reverse_each do |line|
    event = JSON.parse(line) rescue nil
    next unless event && !event["launchID"].to_s.empty?
    launch_id = event["launchID"]
    break
  end
  abort("No launchID found in #{ARGV[1]}") if launch_id.to_s.empty?
  puts launch_id
else
  abort_usage
end
