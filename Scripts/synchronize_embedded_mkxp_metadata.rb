#!/usr/bin/env ruby
# frozen_string_literal: true

require "digest"
require "json"
require "tempfile"

EXPECTED_VARIANTS = %w[ruby18 ruby19 ruby30].freeze
EXPECTED_EXECUTABLE = "mkxp-z-arm64"
SHARED_VARIANT = "ruby30"
SHARED_FILE = %r{\AContents/(?:Game|Frameworks)/[A-Za-z0-9][A-Za-z0-9._-]*\z}.freeze

# SHA-256 of the files a helper takes from SHARED_VARIANT instead of its own copy.
def shared_file_digests(root, variant, metadata)
  files = metadata["sharedFiles"]
  return nil if files.nil? && metadata["sharedVariant"].nil?
  unless variant != SHARED_VARIANT && metadata["sharedVariant"] == SHARED_VARIANT &&
         files.is_a?(Hash) && !files.empty? && files.keys.all? { |file| file.match?(SHARED_FILE) }
    abort_with("#{variant} shared files are invalid")
  end
  files.keys.to_h do |file|
    shared = File.join(root, SHARED_VARIANT, "mkxp-z.app", file)
    own = File.join(root, variant, "mkxp-z.app", file)
    if !File.file?(shared) || File.symlink?(shared) || File.exist?(own) || File.symlink?(own)
      abort_with("#{variant} shared file is missing or repeated: #{file}")
    end
    [file, Digest::SHA256.file(shared).hexdigest]
  end
end

class RejectDuplicateKeysHash < Hash
  def []=(key, value)
    raise JSON::ParserError, "duplicate key: #{key}" if key?(key)

    super
  end
end

def abort_with(message)
  warn("embedded-helper-metadata error: #{message}")
  exit(1)
end

mode = ARGV.shift
root_argument = ARGV.shift
unless %w[--update --verify].include?(mode) &&
       root_argument &&
       ARGV.empty?
  abort_with(
    "usage: #{$PROGRAM_NAME} --update|--verify /path/to/Resources/MKXP"
  )
end

root = File.expand_path(root_argument)
unless File.directory?(root) && !File.symlink?(root)
  abort_with("helper root is not a real directory: #{root}")
end

observed_variants = Dir.children(root).select do |entry|
  File.directory?(File.join(root, entry))
end.sort
unless observed_variants == EXPECTED_VARIANTS
  abort_with(
    "expected variants #{EXPECTED_VARIANTS.join(",")}; " \
    "found #{observed_variants.join(",")}"
  )
end

EXPECTED_VARIANTS.each do |variant|
  variant_root = File.join(root, variant)
  metadata_path = File.join(variant_root, "metadata.json")
  helper_app = File.join(variant_root, "mkxp-z.app")
  if File.symlink?(variant_root) ||
     File.symlink?(helper_app) ||
     !File.directory?(helper_app)
    abort_with("#{variant} helper hierarchy contains a symlink or is missing")
  end
  unless File.file?(metadata_path) && !File.symlink?(metadata_path)
    abort_with("#{variant} metadata is missing or is a symlink")
  end

  begin
    parsed_metadata = JSON.parse(
      File.binread(metadata_path),
      object_class: RejectDuplicateKeysHash
    )
    metadata = Hash[parsed_metadata.map { |key, value| [key, value] }]
  rescue StandardError => error
    abort_with("#{variant} metadata is invalid JSON: #{error.message}")
  end
  unless metadata.is_a?(Hash) &&
         metadata["schemaVersion"] == 3 &&
         metadata["variant"] == variant &&
         metadata["actualExecutable"] == EXPECTED_EXECUTABLE
    abort_with("#{variant} metadata identity is invalid")
  end

  executable_path = File.join(
    helper_app,
    "Contents",
    "MacOS",
    EXPECTED_EXECUTABLE
  )
  unless File.file?(executable_path) &&
         File.executable?(executable_path) &&
         !File.symlink?(executable_path)
    abort_with("#{variant} final executable is missing, unsafe, or not executable")
  end

  executable_sha256 = Digest::SHA256.file(executable_path).hexdigest
  shared_files = shared_file_digests(root, variant, metadata)
  if mode == "--update"
    metadata["executableSHA256"] = executable_sha256
    metadata["sharedFiles"] = shared_files if shared_files
    original_mode = File.stat(metadata_path).mode & 0o777
    temporary = Tempfile.new(
      [".metadata-", ".json"],
      variant_root,
      binmode: true
    )
    begin
      temporary.write(JSON.pretty_generate(metadata) + "\n")
      temporary.flush
      temporary.fsync
      File.chmod(original_mode, temporary.path)
      temporary.close
      File.rename(temporary.path, metadata_path)
    ensure
      temporary.close! unless temporary.closed?
    end
  end

  recorded_sha256 = if mode == "--update"
                      executable_sha256
                    else
                      metadata["executableSHA256"]
                    end
  unless recorded_sha256.is_a?(String) &&
         recorded_sha256.match?(/\A[0-9a-f]{64}\z/) &&
         recorded_sha256 == executable_sha256
    abort_with(
      "#{variant} metadata SHA does not match the final signed executable"
    )
  end
  if mode == "--verify" && shared_files && metadata["sharedFiles"].to_h != shared_files
    abort_with("#{variant} metadata SHA does not match its shared files")
  end
  puts(
    "embedded-helper-metadata #{mode.delete_prefix("--")}: " \
    "#{variant}=#{executable_sha256}"
  )
end

puts(
  "embedded-helper-metadata #{mode.delete_prefix("--")}: " \
  "PASS root=#{root}"
)
