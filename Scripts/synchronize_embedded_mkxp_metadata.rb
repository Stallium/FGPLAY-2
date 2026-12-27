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
# With `by_code` libraries are known by their code, which signing again keeps.
def shared_file_digests(root, variant, metadata, by_code:)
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
    [file, (executable_code_sha256(shared) if by_code) || Digest::SHA256.file(shared).hexdigest]
  end
end

# SHA-256 of a 64-bit executable as if it had no signature, the same value as
# RuntimeCodeIdentity.executableCodeSHA256 in the app: the bytes before the
# signature, with zeros in the header fields that hold a size that depends on it.
def executable_code_sha256(path)
  data = File.binread(path)
  return nil unless data.byteslice(0, 4) == "\xCF\xFA\xED\xFE".b

  signature_offset = nil
  size_fields = []
  cursor = 32
  data.byteslice(16, 4).unpack1("V").times do
    command, size = data.byteslice(cursor, 8).to_s.unpack("VV")
    return nil if size.nil? || size < 8

    if command == 0x1d
      signature_offset, signature_size = data.byteslice(cursor + 8, 8).unpack("VV")
      return nil unless signature_offset + signature_size == data.bytesize

      size_fields << [cursor + 12, 4]
    elsif command == 0x19 && data.byteslice(cursor + 8, 16) == "__LINKEDIT".b.ljust(16, "\0")
      size_fields << [cursor + 32, 8] << [cursor + 48, 8]
    end
    cursor += size
  end
  return nil unless signature_offset

  code = data.byteslice(0, signature_offset)
  size_fields.each { |offset, length| code[offset, length] = "\0".b * length }
  Digest::SHA256.hexdigest(code)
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

if ARGV.length == 2 && ARGV.first == "--code-sha256"
  puts(executable_code_sha256(ARGV.last) || abort_with("not a signed executable: #{ARGV.last}"))
  exit
end

mode = ARGV.shift
root_argument = ARGV.shift
# --update-resignable also records the fingerprint that survives a new signature.
resignable = mode == "--update-resignable"
mode = "--update" if resignable
# After the App Store export signs the helpers again only their code is the same.
resigned = mode == "--verify-resigned"
mode = "--verify" if resigned
unless %w[--update --verify].include?(mode) &&
       root_argument &&
       ARGV.empty?
  abort_with(
    "usage: #{$PROGRAM_NAME} --update|--update-resignable|--verify|--verify-resigned /path/to/Resources/MKXP, " \
    "or --code-sha256 /path/to/executable"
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
  by_code = resignable || (mode == "--verify" && metadata.key?("executableCodeSHA256"))
  shared_files = shared_file_digests(root, variant, metadata, by_code: by_code)
  code_sha256 = executable_code_sha256(executable_path) if by_code
  abort_with("#{variant} executable is not signed") if resignable && code_sha256.nil?
  if mode == "--update"
    metadata["executableSHA256"] = executable_sha256
    if resignable
      metadata["executableCodeSHA256"] = code_sha256
    else
      metadata.delete("executableCodeSHA256")
    end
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

  abort_with("#{variant} metadata has no fingerprint of its code") if resigned && !by_code
  recorded_sha256 = if mode == "--update" || resigned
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
  if mode == "--verify" && metadata["executableCodeSHA256"] != code_sha256
    abort_with("#{variant} metadata does not match the code of its executable")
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
