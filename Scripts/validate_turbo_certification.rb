#!/usr/bin/env ruby
# frozen_string_literal: true

require "digest"
require "find"
require "json"
require "optparse"
require "time"

class RejectDuplicateKeysHash < Hash
  def []=(key, value)
    raise JSON::ParserError, "duplicate key: #{key}" if key?(key)

    super
  end
end

def read_integer(data, offset, bytes, endian)
  raise "malformed Mach-O" unless offset >= 0 && offset + bytes <= data.bytesize

  format = case [bytes, endian]
           when [4, :big] then "L>"
           when [4, :little] then "L<"
           when [8, :big] then "Q>"
           when [8, :little] then "Q<"
           else raise "unsupported integer width"
           end
  data.byteslice(offset, bytes).unpack1(format)
end

def thin_macho_signature_ranges(data, base, size, endian, is_64_bit)
  header_size = is_64_bit ? 32 : 28
  raise "malformed Mach-O" unless base >= 0 && size >= header_size &&
    base + size <= data.bytesize

  command_count = read_integer(data, base + 16, 4, endian)
  command_bytes = read_integer(data, base + 20, 4, endian)
  raise "malformed Mach-O" unless command_count <= 4_096 &&
    command_bytes <= size - header_size

  commands_end = base + header_size + command_bytes
  cursor = base + header_size
  ranges = []
  command_count.times do
    raise "malformed Mach-O" unless cursor + 8 <= commands_end

    command = read_integer(data, cursor, 4, endian)
    command_size = read_integer(data, cursor + 4, 4, endian)
    raise "malformed Mach-O" unless command_size >= 8 &&
      cursor + command_size <= commands_end

    if command == 0x1d
      raise "malformed Mach-O" unless command_size >= 16

      relative_offset = read_integer(data, cursor + 8, 4, endian)
      signature_size = read_integer(data, cursor + 12, 4, endian)
      raise "malformed Mach-O" unless signature_size.positive? &&
        relative_offset >= header_size + command_bytes &&
        relative_offset + signature_size <= size

      ranges << ((base + relative_offset)...(base + relative_offset + signature_size))
    end
    cursor += command_size
  end
  raise "malformed Mach-O" unless cursor == commands_end

  ranges
end

def macho_code_signature_ranges(data)
  return [] if data.bytesize < 4

  magic = read_integer(data, 0, 4, :big)
  thin_formats = {
    0xfeedface => [:big, false],
    0xcefaedfe => [:little, false],
    0xfeedfacf => [:big, true],
    0xcffaedfe => [:little, true]
  }
  if thin_formats.key?(magic)
    endian, is_64_bit = thin_formats.fetch(magic)
    return thin_macho_signature_ranges(
      data, 0, data.bytesize, endian, is_64_bit
    )
  end

  fat_formats = {
    0xcafebabe => [:big, false],
    0xbebafeca => [:little, false],
    0xcafebabf => [:big, true],
    0xbfbafeca => [:little, true]
  }
  return [] unless fat_formats.key?(magic)

  endian, is_64_bit = fat_formats.fetch(magic)
  architecture_count = read_integer(data, 4, 4, endian)
  raise "malformed Mach-O" unless architecture_count.between?(1, 64)

  entry_size = is_64_bit ? 32 : 20
  raise "malformed Mach-O" unless 8 + architecture_count * entry_size <=
    data.bytesize

  ranges = []
  architecture_count.times do |index|
    entry = 8 + index * entry_size
    if is_64_bit
      offset = read_integer(data, entry + 8, 8, endian)
      size = read_integer(data, entry + 16, 8, endian)
    else
      offset = read_integer(data, entry + 8, 4, endian)
      size = read_integer(data, entry + 12, 4, endian)
    end
    raise "malformed Mach-O" unless size >= 4 && offset + size <= data.bytesize

    slice_magic = read_integer(data, offset, 4, :big)
    slice_format = thin_formats[slice_magic]
    raise "malformed Mach-O" unless slice_format

    slice_endian, slice_is_64_bit = slice_format
    ranges.concat(
      thin_macho_signature_ranges(
        data, offset, size, slice_endian, slice_is_64_bit
      )
    )
  end

  ranges.sort_by!(&:begin)
  ranges.each_cons(2) do |previous, following|
    raise "overlapping Mach-O signatures" if previous.end > following.begin
  end
  ranges
end

def fingerprint_code_files(files, algorithm)
  raise "host app contains no code files" if files.empty?

  digest = Digest::SHA256.new
  digest.update("#{algorithm}\n")
  canonical_paths = {}
  files.sort_by(&:first).each do |relative, path|
    canonical = relative.unicode_normalize(:nfc).downcase
    raise "ambiguous host code path: #{relative}" if canonical_paths[canonical]

    canonical_paths[canonical] = true
    data = File.binread(path)
    excluded_ranges = macho_code_signature_ranges(data)
    descriptor = excluded_ranges.map do |range|
      "#{range.begin}:#{range.end - range.begin};"
    end.join
    digest.update("#{canonical}\0#{data.bytesize}\0")
    digest.update("codesig:#{descriptor}\0")
    cursor = 0
    excluded_ranges.each do |range|
      digest.update(data.byteslice(cursor, range.begin - cursor)) if
        cursor < range.begin
      cursor = range.end
    end
    digest.update(data.byteslice(cursor, data.bytesize - cursor)) if
      cursor < data.bytesize
  end
  digest.hexdigest
end

def macos_host_code_fingerprint(bundle_path)
  root = File.expand_path(bundle_path)
  raise "host app is not a directory: #{root}" unless File.directory?(root)
  raise "host app must not be a symbolic link: #{root}" if File.symlink?(root)

  files = []
  ["Contents/MacOS", "Contents/Frameworks"].each do |relative_root|
    directory = File.join(root, relative_root)
    next unless File.directory?(directory)

    Find.find(directory) do |path|
      next if path == directory

      if File.symlink?(path)
        Find.prune if File.directory?(path)
        next
      end
      if File.basename(path).start_with?(".")
        Find.prune if File.directory?(path)
        next
      end
      next unless File.file?(path)

      relative = path.delete_prefix("#{root}/").unicode_normalize(:nfc)
      components = relative.split("/")
      next if components.include?("_CodeSignature")
      next if relative.start_with?("Contents/Frameworks/") &&
        components.include?("Resources")

      files << [relative, path]
    end
  end

  fingerprint_code_files(files, "rpgmr-macos-host-code-v2")
end

def macho_file?(path)
  data = File.binread(path, 4)
  return false if data.bytesize < 4

  [
    0xfeedface, 0xcefaedfe, 0xfeedfacf, 0xcffaedfe,
    0xcafebabe, 0xbebafeca, 0xcafebabf, 0xbfbafeca
  ].include?(read_integer(data, 0, 4, :big))
end

def ios_host_code_fingerprint(bundle_path)
  root = File.expand_path(bundle_path)
  raise "host app is not a directory: #{root}" unless File.directory?(root)
  raise "host app must not be a symbolic link: #{root}" if File.symlink?(root)

  recursive_code_roots = %w[Frameworks PlugIns].freeze
  files = []
  Find.find(root) do |path|
    next if path == root

    relative = path.delete_prefix("#{root}/").unicode_normalize(:nfc)
    components = relative.split("/")
    if File.symlink?(path)
      Find.prune if File.directory?(path)
      next
    end
    if File.directory?(path)
      if components.include?("_CodeSignature") ||
         components.include?("Resources") ||
         !recursive_code_roots.include?(components.first)
        Find.prune
      end
      next
    end
    next unless File.file?(path)
    next unless components.length == 1 ||
      recursive_code_roots.include?(components.first)
    next if components.include?("_CodeSignature") ||
      components.include?("Resources")
    next unless macho_file?(path)

    files << [relative, path]
  end

  fingerprint_code_files(files, "rpgmr-ios-host-code-v1")
end

options = {}
parser = OptionParser.new do |arguments|
  arguments.banner = "Usage: #{File.basename($PROGRAM_NAME)} --certificate FILE [expectations]"
  arguments.on("--certificate FILE", "Certificate JSON to validate") { |value| options[:certificate] = value }
  arguments.on("--platform VALUE", %w[iOS macOS], "Expected platform") { |value| options[:platform] = value }
  arguments.on("--backend VALUE", %w[linkedMKXP helperMKXP], "Expected backend") { |value| options[:backend] = value }
  arguments.on("--profile VALUE", "Expected profile identifier") { |value| options[:profile] = value }
  arguments.on("--game-sha256 VALUE", "Expected game-content SHA-256") { |value| options[:game] = value }
  arguments.on("--engine-sha256 VALUE", "Expected engine/helper SHA-256") { |value| options[:engine] = value }
  arguments.on("--host-sha256 VALUE", "Expected host-build SHA-256") { |value| options[:host] = value }
  arguments.on(
    "--runtime-config-sha256 VALUE",
    "Expected effective runtime-configuration SHA-256"
  ) { |value| options[:runtime_config] = value }
  arguments.on(
    "--host-app APP",
    "Compute expected host fingerprint from signed Apple app code"
  ) { |value| options[:host_app] = value }
  arguments.on("--evidence FILE", "Evidence artifact whose SHA-256 must match") { |value| options[:evidence] = value }
  arguments.on(
    "--structure-only",
    "Validate schema only; never use this mode to approve packaging"
  ) { options[:structure_only] = true }
end
parser.parse!

abort(parser.to_s) unless options[:certificate]
abort("--evidence is required unless --structure-only is explicit") unless
  options[:evidence] || options[:structure_only]

errors = []
certificate_path = File.expand_path(options[:certificate])
unless File.file?(certificate_path) && !File.symlink?(certificate_path)
  abort("certificate must be a regular, non-symbolic-link file: #{certificate_path}")
end
unless options[:structure_only]
  required_expectations = {
    "--platform" => options[:platform],
    "--backend" => options[:backend],
    "--profile" => options[:profile],
    "--game-sha256" => options[:game],
    "--engine-sha256" => options[:engine],
    "--runtime-config-sha256" => options[:runtime_config]
  }
  missing_expectations = required_expectations.each_with_object([]) do |
    (flag, value), missing
  |
    missing << flag unless value
  end
  unless options[:host] || options[:host_app]
    missing_expectations << "--host-sha256 or --host-app"
  end
  unless missing_expectations.empty?
    abort(
      "full validation requires external expectations: " +
      missing_expectations.join(", ")
    )
  end
end
begin
  certificate_bytes = File.binread(certificate_path)
  raise JSON::ParserError, "certificate exceeds 65536 bytes" if
    certificate_bytes.bytesize > 65_536

  document = JSON.parse(
    certificate_bytes,
    object_class: RejectDuplicateKeysHash
  )
rescue StandardError => error
  abort("Invalid certificate JSON: #{error.message}")
end
abort("Invalid certificate JSON: root must be an object") unless document.is_a?(Hash)

if options[:host_app]
  begin
    computed_host = case options[:platform]
                    when "iOS"
                      ios_host_code_fingerprint(options[:host_app])
                    when "macOS"
                      macos_host_code_fingerprint(options[:host_app])
                    else
                      raise "--platform iOS or macOS is required with --host-app"
                    end
    puts("Host code fingerprint: #{computed_host}")
    if options[:host] && options[:host] != computed_host
      errors << "--host-sha256 does not match --host-app code fingerprint"
    end
    options[:host] = computed_host
  rescue StandardError => error
    errors << "cannot fingerprint --host-app: #{error.message}"
  end
end

required_keys = %w[
  schemaVersion
  profileIdentifier
  platform
  backend
  gameContentFingerprint
  engineSourceFingerprint
  hostBuildFingerprint
  runtimeConfigurationAlgorithm
  runtimeConfigurationFingerprint
  allowedScales
  audioPolicy
  nativeControlStrategy
  certifiesWholeRuntime
  evidenceSHA256
  certifiedAt
].freeze
unknown_keys = document.keys - required_keys
missing_keys = required_keys - document.keys
errors << "missing keys: #{missing_keys.join(", ")}" unless missing_keys.empty?
errors << "unknown keys: #{unknown_keys.join(", ")}" unless unknown_keys.empty?

sha256 = /\A[0-9a-f]{64}\z/
fingerprint_fields = %w[
  gameContentFingerprint
  engineSourceFingerprint
  hostBuildFingerprint
  runtimeConfigurationFingerprint
  evidenceSHA256
]
fingerprint_fields.each do |field|
  errors << "#{field} must be a lowercase SHA-256" unless document[field].is_a?(String) &&
    document[field].match?(sha256) &&
    document[field] != ("0" * 64)
end

errors << "schemaVersion must be 2" unless document["schemaVersion"] == 2
errors << "profileIdentifier must match [a-z0-9_-]{1,128}" unless
  document["profileIdentifier"].is_a?(String) &&
  document["profileIdentifier"].match?(/\A[a-z0-9_-]{1,128}\z/)
errors << "platform must be iOS or macOS" unless %w[iOS macOS].include?(document["platform"])
errors << "backend must be linkedMKXP or helperMKXP" unless %w[linkedMKXP helperMKXP].include?(document["backend"])
if document["platform"] == "iOS" && document["backend"] != "linkedMKXP"
  errors << "iOS requires linkedMKXP"
end
if document["platform"] == "macOS" && document["backend"] != "helperMKXP"
  errors << "macOS requires helperMKXP"
end
unless document["runtimeConfigurationAlgorithm"] ==
       "rpgmr-turbo-runtime-config-v1"
  errors <<
    "runtimeConfigurationAlgorithm must be rpgmr-turbo-runtime-config-v1"
end

scales = document["allowedScales"]
unless scales.is_a?(Array) && !scales.empty? &&
       scales.uniq == scales &&
       scales.all? { |scale| [1250, 1500, 2000].include?(scale) }
  errors << "allowedScales must be a unique non-empty subset of 1250, 1500, 2000"
end
errors << "audioPolicy must be mutedOutput" unless document["audioPolicy"] == "mutedOutput"
unless document["nativeControlStrategy"] == "hostOnly"
  errors << "nativeControlStrategy must be hostOnly"
end
errors << "certifiesWholeRuntime must be true" unless document["certifiesWholeRuntime"] == true

certified_at = document["certifiedAt"]
unless certified_at.is_a?(String) &&
       certified_at.match?(
         /\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,9})?Z\z/
       )
  errors << "certifiedAt must be an ISO-8601 UTC timestamp ending in Z"
else
  begin
    parsed_time = Time.iso8601(certified_at)
    errors << "certifiedAt must not be in the future" if
      parsed_time > Time.now.utc + 300
  rescue StandardError
    errors << "certifiedAt must be an ISO-8601 timestamp"
  end
end

expectations = {
  "platform" => options[:platform],
  "backend" => options[:backend],
  "profileIdentifier" => options[:profile],
  "gameContentFingerprint" => options[:game],
  "engineSourceFingerprint" => options[:engine],
  "hostBuildFingerprint" => options[:host],
  "runtimeConfigurationFingerprint" => options[:runtime_config]
}
expectations.each do |field, expected|
  next unless expected

  errors << "#{field} does not match expected value" unless document[field] == expected
end

if options[:evidence]
  evidence_path = File.expand_path(options[:evidence])
  if File.file?(evidence_path)
    digest = Digest::SHA256.file(evidence_path).hexdigest
    errors << "evidenceSHA256 does not match #{evidence_path}" unless
      document["evidenceSHA256"] == digest
  else
    errors << "evidence file not found: #{evidence_path}"
  end
end

unless errors.empty?
  warn("Turbo certificate rejected:")
  errors.each { |error| warn("- #{error}") }
  exit(1)
end

puts("Turbo certificate valid: #{certificate_path}")
puts("Factors: #{scales.sort.join(", ")}")
puts("WARNING: structure-only validation is not a packaging approval") if
  options[:structure_only]
