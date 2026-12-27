#!/usr/bin/env ruby
# frozen_string_literal: true

require "digest"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"

SYNCHRONIZER = File.expand_path(
  "synchronize_embedded_mkxp_metadata.rb",
  __dir__
).freeze
VARIANTS = %w[ruby18 ruby19 ruby30].freeze

def run_synchronizer(*arguments)
  Open3.capture3(RbConfig.ruby, SYNCHRONIZER, *arguments)
end

def check(condition, message)
  raise(message) unless condition
end

Dir.mktmpdir("rpgmr-embedded-helper-metadata-") do |root|
  VARIANTS.each do |variant|
    variant_root = File.join(root, variant)
    executable = File.join(
      variant_root,
      "mkxp-z.app",
      "Contents",
      "MacOS",
      "mkxp-z-arm64"
    )
    FileUtils.mkdir_p(File.dirname(executable))
    File.binwrite(executable, "signed-executable-#{variant}-v1")
    File.chmod(0o755, executable)
    File.write(
      File.join(variant_root, "metadata.json"),
      JSON.pretty_generate(
        "schemaVersion" => 3,
        "variant" => variant,
        "actualExecutable" => "mkxp-z-arm64",
        "executableSHA256" => "0" * 64
      ) + "\n"
    )
  end

  _stdout, _stderr, status = run_synchronizer("--verify", root)
  check(!status.success?, "verification accepted stale embedded metadata")

  stdout, stderr, status = run_synchronizer("--update", root)
  check(status.success?, "update failed:\n#{stdout}\n#{stderr}")
  stdout, stderr, status = run_synchronizer("--verify", root)
  check(status.success?, "verification failed:\n#{stdout}\n#{stderr}")

  ruby19_executable = File.join(
    root,
    "ruby19",
    "mkxp-z.app",
    "Contents",
    "MacOS",
    "mkxp-z-arm64"
  )
  File.binwrite(ruby19_executable, "signed-executable-ruby19-v2")
  File.chmod(0o755, ruby19_executable)
  _stdout, _stderr, status = run_synchronizer("--verify", root)
  check(!status.success?, "verification accepted a post-metadata re-sign")

  stdout, stderr, status = run_synchronizer("--update", root)
  check(status.success?, "second update failed:\n#{stdout}\n#{stderr}")
  ruby19_metadata = JSON.parse(
    File.read(File.join(root, "ruby19", "metadata.json"))
  )
  check(
    ruby19_metadata.fetch("executableSHA256") ==
      Digest::SHA256.file(ruby19_executable).hexdigest,
    "updated metadata does not fingerprint the final executable"
  )

  # ruby18 takes its soundbank from ruby30: its identity has to cover it.
  soundbank = File.join(root, "ruby30", "mkxp-z.app", "Contents", "Game", "soundfont.sf2")
  FileUtils.mkdir_p(File.dirname(soundbank))
  File.binwrite(soundbank, "soundbank v1")
  shared_path = File.join(root, "ruby18", "metadata.json")
  shared = JSON.parse(File.read(shared_path))
  shared["sharedVariant"] = "ruby30"
  shared["sharedFiles"] = { "Contents/Game/soundfont.sf2" => nil }
  File.write(shared_path, JSON.generate(shared))
  _stdout, _stderr, status = run_synchronizer("--verify", root)
  check(!status.success?, "verification accepted shared files without a fingerprint")
  stdout, stderr, status = run_synchronizer("--update", root)
  check(status.success?, "shared update failed:\n#{stdout}\n#{stderr}")
  check(
    JSON.parse(File.read(shared_path)).fetch("sharedFiles") ==
      { "Contents/Game/soundfont.sf2" => Digest::SHA256.file(soundbank).hexdigest },
    "shared files are not fingerprinted"
  )
  stdout, stderr, status = run_synchronizer("--verify", root)
  check(status.success?, "shared verification failed:\n#{stdout}\n#{stderr}")
  File.binwrite(soundbank, "soundbank v2")
  _stdout, _stderr, status = run_synchronizer("--verify", root)
  check(!status.success?, "verification accepted a changed shared file")
  File.delete(soundbank)
  _stdout, _stderr, status = run_synchronizer("--update", root)
  check(!status.success?, "update accepted a missing shared file")
  File.binwrite(soundbank, "soundbank v1")

  # The App Store build is signed again on its way: its code has to stay the same.
  stdout, stderr, status = run_synchronizer("--update", root)
  check(status.success?, "update before the store failed:\n#{stdout}\n#{stderr}")
  _stdout, _stderr, status = run_synchronizer("--verify-resigned", root)
  check(!status.success?, "a download was accepted after being signed again")
  _stdout, _stderr, status = run_synchronizer("--update-resignable", root)
  check(!status.success?, "an unsigned executable was accepted for the store")
  executables = VARIANTS.map { |name| File.join(root, name, "mkxp-z.app", "Contents", "MacOS", "mkxp-z-arm64") }
  library = File.join(root, "ruby30", "mkxp-z.app", "Contents", "Frameworks", "libEGL.dylib")
  FileUtils.mkdir_p(File.dirname(library))
  source = File.join(root, "engine.c")
  File.write(source, "int main(void) { return 0; }\n")
  signed = executables + [library]
  sign = lambda do |identifier|
    signed.each do |path|
      _output, status = Open3.capture2e("/usr/bin/codesign", "--force", "--sign", "-", "--identifier", identifier, path)
      check(status.success?, "codesign failed")
    end
  end
  signed.each do |path|
    output, status = Open3.capture2e("/usr/bin/xcrun", "clang", "-arch", "arm64", "-o", path, source)
    check(status.success?, "clang failed:\n#{output}")
  end
  sign.call("packaged")
  shared = JSON.parse(File.read(shared_path))
  shared["sharedFiles"]["Contents/Frameworks/libEGL.dylib"] = nil
  File.write(shared_path, JSON.generate(shared))
  stdout, stderr, status = run_synchronizer("--update-resignable", root)
  check(status.success?, "store update failed:\n#{stdout}\n#{stderr}")
  %w[--verify --verify-resigned].each do |mode|
    stdout, stderr, status = run_synchronizer(mode, root)
    check(status.success?, "store #{mode} failed:\n#{stdout}\n#{stderr}")
  end
  sign.call("signed.again.by.the.store")
  _stdout, _stderr, status = run_synchronizer("--verify", root)
  check(!status.success?, "strict verification accepted helpers signed again")
  stdout, stderr, status = run_synchronizer("--verify-resigned", root)
  check(status.success?, "helpers signed again were refused:\n#{stdout}\n#{stderr}")
  signed.each do |path|
    original = File.binread(path)
    changed = original.dup
    changed.setbyte(changed.bytesize / 4, changed.getbyte(changed.bytesize / 4) ^ 1)
    File.binwrite(path, changed)
    _stdout, _stderr, status = run_synchronizer("--verify-resigned", root)
    check(!status.success?, "other code was accepted: #{path}")
    File.binwrite(path, original)
  end

  metadata_path = File.join(root, "ruby18", "metadata.json")
  metadata = JSON.parse(File.read(metadata_path))
  metadata["actualExecutable"] = "../escape"
  File.write(metadata_path, JSON.generate(metadata))
  _stdout, _stderr, status = run_synchronizer("--update", root)
  check(!status.success?, "update accepted an unsafe executable identity")
end

puts("Embedded helper metadata synchronizer self-test passed.")
