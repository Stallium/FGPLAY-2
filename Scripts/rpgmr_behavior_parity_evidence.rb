#!/usr/bin/env ruby
# frozen_string_literal: true

require "json"
require "fileutils"
require "optparse"
require "tempfile"
require "time"

POKEMON_Z_ID = "580E7623-7994-41B1-9F2A-67411B3EAE8C"
NUMERIC_FIELDS = %w[
  displayRefreshRate targetFramesPerSecond effectiveFramesPerSecond
  frameTimeP95Milliseconds maximumFrameTimeMilliseconds logicTickP95Milliseconds
  walkingTileMilliseconds runningTileMilliseconds timerRate
  transitionDurationMilliseconds audioDurationMilliseconds
  inputLatencyP95Milliseconds sampleDurationSeconds
].freeze

def abort_validation(message)
  warn("behavior_parity_invalid: #{message}")
  exit(1)
end

def percent_difference(value, reference)
  return value.zero? ? 0.0 : Float::INFINITY if reference.zero?

  ((value - reference).abs / reference.abs) * 100.0
end

def load_samples(paths)
  paths.flat_map do |path|
    payload = JSON.parse(File.read(path))
    samples = payload.is_a?(Hash) ? payload["evidence"] : payload
    abort_validation("#{path} no contiene un array evidence") unless samples.is_a?(Array)
    samples
  rescue Errno::ENOENT, Errno::EACCES, JSON::ParserError => e
    abort_validation("no se pudo leer #{path}: #{e.message}")
  end
end

def validate_sample(sample, profile)
  abort_validation("una muestra no es un objeto JSON") unless sample.is_a?(Hash)
  abort_validation("schemaVersion debe ser 1") unless sample["schemaVersion"] == 1
  abort_validation("gameID no corresponde a Pokemon Z") unless sample["gameID"].to_s.casecmp?(POKEMON_Z_ID)
  abort_validation("platform no reconocida") unless %w[iOS standaloneMac runnerMac].include?(sample["platform"])
  begin
    Time.iso8601(sample.fetch("capturedAt"))
  rescue KeyError, ArgumentError
    abort_validation("capturedAt no es ISO-8601")
  end
  NUMERIC_FIELDS.each do |field|
    value = sample[field]
    abort_validation("#{field} debe ser numérico y positivo") unless value.is_a?(Numeric) && value.finite? && value.positive?
  end
  abort_validation("sampleCount debe ser entero positivo") unless sample["sampleCount"].is_a?(Integer) && sample["sampleCount"].positive?
  abort_validation("profileFingerprint no coincide") unless sample["profileFingerprint"] == profile
  abort_validation("targetFramesPerSecond debe ser 60") unless (sample["targetFramesPerSecond"] - 60.0).abs < 0.001
  abort_validation("effectiveFramesPerSecond es inferior a 58.8") unless sample["effectiveFramesPerSecond"] >= 58.8
  abort_validation("frameTimeP95Milliseconds supera 20.83") unless sample["frameTimeP95Milliseconds"] <= 20.83
  abort_validation("maximumFrameTimeMilliseconds supera 100") unless sample["maximumFrameTimeMilliseconds"] <= 100.0
  abort_validation("logicTickP95Milliseconds supera 20.83") unless sample["logicTickP95Milliseconds"] <= 20.83
  abort_validation("inputLatencyP95Milliseconds supera dos frames") unless sample["inputLatencyP95Milliseconds"] <= (2000.0 / 60.0)
  abort_validation("sampleDurationSeconds debe cubrir diez minutos") unless sample["sampleDurationSeconds"] >= 600.0
  abort_validation("sampleCount debe contener al menos 300 observaciones") unless sample["sampleCount"] >= 300
end

def validate_evidence(samples, requested_profile = nil)
  abort_validation("no hay muestras") if samples.empty?
  profiles = samples.map { |sample| sample["profileFingerprint"] }.uniq
  abort_validation("las muestras mezclan perfiles") unless profiles.length == 1
  profile = requested_profile || profiles.first
  abort_validation("falta profileFingerprint") unless profile.is_a?(String) && !profile.empty?
  samples.each { |sample| validate_sample(sample, profile) }

  ios = samples.select { |sample| sample["platform"] == "iOS" }
  standalone = samples.select { |sample| sample["platform"] == "standaloneMac" }
  runners = samples.select { |sample| sample["platform"] == "runnerMac" }
  abort_validation("se requiere una referencia iOS") if ios.empty?
  abort_validation("se requiere una referencia standaloneMac") if standalone.empty?
  abort_validation("se requieren tres capturas Runner independientes") if runners.length < 3
  abort_validation("las capturas Runner no tienen timestamps independientes") if runners.map { |sample| sample["capturedAt"] }.uniq.length < 3
  abort_validation("falta una captura Runner a 60 Hz") unless runners.any? { |sample| (sample["displayRefreshRate"] - 60.0).abs <= 1.0 }
  abort_validation("falta una captura Runner a refresco distinto") unless runners.any? { |sample| (sample["displayRefreshRate"] - 60.0).abs >= 5.0 }

  reference = ios.first
  (standalone + runners).each do |sample|
    deviations = {
      "walking" => percent_difference(sample["walkingTileMilliseconds"], reference["walkingTileMilliseconds"]),
      "running" => percent_difference(sample["runningTileMilliseconds"], reference["runningTileMilliseconds"]),
      "timer" => percent_difference(sample["timerRate"], reference["timerRate"]),
      "transition" => percent_difference(sample["transitionDurationMilliseconds"], reference["transitionDurationMilliseconds"]),
      "audio" => percent_difference(sample["audioDurationMilliseconds"], reference["audioDurationMilliseconds"])
    }
    limits = { "walking" => 3.0, "running" => 3.0, "timer" => 2.0, "transition" => 3.0, "audio" => 3.0 }
    deviations.each do |name, value|
      abort_validation("#{sample['platform']} #{name} desvía #{format('%.3f', value)}%") if value > limits.fetch(name)
    end
  end
  profile
end

def write_atomic(path, payload)
  destination = File.expand_path(path)
  directory = File.dirname(destination)
  FileUtils.mkdir_p(directory)
  Tempfile.create(["behavior-parity", ".json"], directory) do |file|
    file.write(JSON.pretty_generate(payload))
    file.write("\n")
    file.flush
    file.fsync
    File.rename(file.path, destination)
  end
end

def valid_fixture(platform, captured_at, refresh, scale = 1.0)
  {
    "schemaVersion" => 1,
    "gameID" => POKEMON_Z_ID,
    "capturedAt" => captured_at,
    "platform" => platform,
    "displayRefreshRate" => refresh,
    "targetFramesPerSecond" => 60.0,
    "effectiveFramesPerSecond" => 59.8,
    "frameTimeP95Milliseconds" => 18.0,
    "maximumFrameTimeMilliseconds" => 90.0,
    "logicTickP95Milliseconds" => 18.0,
    "walkingTileMilliseconds" => 1000.0 * scale,
    "runningTileMilliseconds" => 700.0 * scale,
    "timerRate" => scale,
    "transitionDurationMilliseconds" => 500.0 * scale,
    "audioDurationMilliseconds" => 1000.0 * scale,
    "inputLatencyP95Milliseconds" => 20.0,
    "sampleDurationSeconds" => 600.0,
    "sampleCount" => 36_000,
    "profileFingerprint" => "fixture-profile"
  }
end

options = {}
parser = OptionParser.new do |opts|
  opts.banner = "Usage: #{File.basename($PROGRAM_NAME)} --output PATH [--profile SHA256] sample.json ..."
  opts.on("--output PATH") { |value| options[:output] = value }
  opts.on("--profile SHA256") { |value| options[:profile] = value }
  opts.on("--self-test") { options[:self_test] = true }
end
parser.parse!

if options[:self_test]
  now = Time.now.utc
  samples = [
    valid_fixture("iOS", (now - 50).iso8601(6), 60.0),
    valid_fixture("standaloneMac", (now - 40).iso8601(6), 60.0, 1.01),
    valid_fixture("runnerMac", (now - 30).iso8601(6), 60.0, 1.005),
    valid_fixture("runnerMac", (now - 20).iso8601(6), 120.0, 1.005),
    valid_fixture("runnerMac", (now - 10).iso8601(6), 60.0, 1.005)
  ]
  validate_evidence(samples, "fixture-profile")
  puts("PASS rpgmr_behavior_parity_evidence self-test")
  exit(0)
end

abort_validation("falta --output") unless options[:output]
abort_validation("falta al menos un archivo de muestra") if ARGV.empty?
samples = load_samples(ARGV)
profile = validate_evidence(samples, options[:profile])
write_atomic(options[:output], {
  "schemaVersion" => 1,
  "gameID" => POKEMON_Z_ID,
  "profileFingerprint" => profile,
  "assembledAt" => Time.now.utc.iso8601(6),
  "evidence" => samples
})
puts("behavior_parity_valid samples=#{samples.length} output=#{File.expand_path(options[:output])}")
