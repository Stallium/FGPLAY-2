# Behavioral fixture for realidea_graphics_directory_probe_v2.
require "tmpdir"
require "fileutils"

Dir.mktmpdir("realidea-directory-probe") do |root|
  characters = File.join(root, "Graphics", "Characters")
  FileUtils.mkdir_p(characters)

  def canonicalize(file)
    file
  end

  def safeExists?(file)
    File.exist?(file)
  end

  def pbGetFileChar(file)
    file = canonicalize(file)
    return nil if !safeExists?(file)
    return nil if File.directory?(file)

    File.open(file, "rb") { |stream| return stream.read(1) }
  rescue Errno::ENOENT, Errno::EINVAL, Errno::EACCES
    nil
  end

  raise "directory probe must be neutral" unless pbGetFileChar(characters).nil?

  character = File.join(characters, "hero.png")
  File.binwrite(character, "\x89PNG")
  raise "regular file probe changed" unless pbGetFileChar(character).bytes == [0x89]
end

puts "realidea-directory-probe-fixture: PASS"
