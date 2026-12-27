#!/usr/bin/env ruby
# frozen_string_literal: true

require "digest"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"

VALIDATOR = File.expand_path(
  "validate_turbo_certification.rb",
  __dir__
).freeze

def check(condition, message)
  raise(message) unless condition
end

def run_validator(*arguments)
  Open3.capture3(RbConfig.ruby, VALIDATOR, *arguments)
end

def valid_certificate(evidence_sha256)
  {
    "schemaVersion" => 2,
    "profileIdentifier" => "pokemon_realidea",
    "platform" => "iOS",
    "backend" => "linkedMKXP",
    "gameContentFingerprint" => "1" * 64,
    "engineSourceFingerprint" => "2" * 64,
    "hostBuildFingerprint" => "3" * 64,
    "runtimeConfigurationAlgorithm" => "rpgmr-turbo-runtime-config-v1",
    "runtimeConfigurationFingerprint" => "4" * 64,
    "allowedScales" => [1250, 1500, 2000],
    "audioPolicy" => "mutedOutput",
    "nativeControlStrategy" => "hostOnly",
    "certifiesWholeRuntime" => true,
    "evidenceSHA256" => evidence_sha256,
    "certifiedAt" => "2026-01-01T00:00:00Z"
  }
end

Dir.mktmpdir("rpgmr-turbo-validator-") do |directory|
  evidence_path = File.join(directory, "evidence.zip")
  File.binwrite(evidence_path, "deterministic-evidence")
  evidence_sha256 = Digest::SHA256.file(evidence_path).hexdigest
  certificate_path = File.join(directory, "certificate.json")
  certificate = valid_certificate(evidence_sha256)
  File.write(certificate_path, JSON.pretty_generate(certificate))

  stdout, stderr, status = run_validator(
    "--certificate", certificate_path,
    "--structure-only"
  )
  check(status.success?, "valid structure rejected:\n#{stdout}\n#{stderr}")

  full_arguments = [
    "--certificate", certificate_path,
    "--platform", "iOS",
    "--backend", "linkedMKXP",
    "--profile", "pokemon_realidea",
    "--game-sha256", "1" * 64,
    "--engine-sha256", "2" * 64,
    "--host-sha256", "3" * 64,
    "--runtime-config-sha256", "4" * 64,
    "--evidence", evidence_path
  ]
  stdout, stderr, status = run_validator(*full_arguments)
  check(status.success?, "valid full certificate rejected:\n#{stdout}\n#{stderr}")

  invalid_cases = {
    "UTC offsets that do not end in Z" => lambda do |value|
      value["certifiedAt"] = "2026-01-01T00:00:00+00:00"
    end,
    "zero fingerprints" => lambda do |value|
      value["engineSourceFingerprint"] = "0" * 64
    end,
    "duplicate or unsupported scales" => lambda do |value|
      value["allowedScales"] = [1250, 1250, 3000]
    end,
    "unknown fields" => lambda do |value|
      value["selfApproved"] = true
    end,
    "platform/backend mismatch" => lambda do |value|
      value["backend"] = "helperMKXP"
    end
  }
  invalid_cases.each do |description, mutation|
    rejected = Marshal.load(Marshal.dump(certificate))
    mutation.call(rejected)
    File.write(certificate_path, JSON.generate(rejected))
    _stdout, _stderr, status = run_validator(
      "--certificate", certificate_path,
      "--structure-only"
    )
    check(!status.success?, "validator accepted #{description}")
  end

  duplicate_json = JSON.generate(certificate).sub(
    '{"schemaVersion":2,',
    '{"schemaVersion":2,"schemaVersion":2,'
  )
  File.write(certificate_path, duplicate_json)
  _stdout, _stderr, status = run_validator(
    "--certificate", certificate_path,
    "--structure-only"
  )
  check(!status.success?, "validator accepted a duplicate JSON key")

  oversized_json = JSON.generate(certificate) +
    (" " * (65_537 - JSON.generate(certificate).bytesize))
  File.binwrite(certificate_path, oversized_json)
  _stdout, _stderr, status = run_validator(
    "--certificate", certificate_path,
    "--structure-only"
  )
  check(!status.success?, "validator accepted a certificate over 65536 bytes")

  File.write(certificate_path, JSON.generate(certificate))
  _stdout, _stderr, status = run_validator(
    "--certificate", certificate_path
  )
  check(
    !status.success?,
    "validator approved a certificate without evidence or external expectations"
  )
end

puts("Turbo certification validator self-test passed.")
