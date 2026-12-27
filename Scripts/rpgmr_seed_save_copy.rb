#!/usr/bin/env ruby
# frozen_string_literal: true

require "digest"
require "fileutils"
require "find"
require "json"
require "pathname"
require "tmpdir"

SAVE_EXTENSION = /\.(?:rxdata|rvdata2?|rpgsave|sav|save)\z/i

def copy_seed_saves(source_path, destination_path, manifest_path, game_id)
  source = Pathname.new(source_path).expand_path
  destination = Pathname.new(destination_path).expand_path
  manifest = Pathname.new(manifest_path).expand_path

  source_stat = File.lstat(source)
  raise "seed save root must be a real directory: #{source}" unless source_stat.directory? && !source_stat.symlink?

  FileUtils.mkdir_p(destination)
  raise "isolated save root is not a directory: #{destination}" unless destination.directory? && !destination.symlink?
  raise "isolated save root must be empty before seeding: #{destination}" unless destination.children.empty?

  entries = []
  save_artifact_count = 0
  Find.find(source.to_s) do |path_string|
    path = Pathname.new(path_string)
    next if path == source

    stat = File.lstat(path)
    relative = path.relative_path_from(source)
    raise "unsafe seed save path: #{relative}" if relative.absolute? || relative.each_filename.include?("..")
    raise "seed saves cannot contain symlinks: #{relative}" if stat.symlink?

    output = destination.join(relative)
    if stat.directory?
      FileUtils.mkdir_p(output)
      File.chmod((stat.mode & 0o777) | 0o700, output)
      entries << { "relativePath" => relative.to_s, "type" => "directory" }
    elsif stat.file?
      FileUtils.mkdir_p(output.dirname)
      FileUtils.copy_file(path, output)
      File.chmod((stat.mode & 0o777) | 0o600, output)
      digest = Digest::SHA256.file(output).hexdigest
      save_artifact_count += 1 if relative.to_s.match?(SAVE_EXTENSION)
      entries << {
        "relativePath" => relative.to_s,
        "type" => "file",
        "size" => stat.size,
        "sha256" => digest
      }
    else
      raise "seed saves contain an unsupported filesystem node: #{relative}"
    end
  end

  raise "seed save root contains no recognized save artifact" if save_artifact_count.zero?

  payload = {
    "schemaVersion" => 1,
    "gameID" => game_id,
    "copiedEntryCount" => entries.length,
    "saveArtifactCount" => save_artifact_count,
    "entries" => entries.sort_by { |entry| entry.fetch("relativePath") }
  }
  FileUtils.mkdir_p(manifest.dirname)
  File.write(manifest, JSON.pretty_generate(payload))
  payload
end

def self_test
  Dir.mktmpdir("rpgmr-seed-copy-self-test") do |root|
    source = File.join(root, "source")
    destination = File.join(root, "isolated", "Saves", "GAME-ID")
    manifest = File.join(root, "report", "seed-saves.json")
    FileUtils.mkdir_p(File.join(source, "slot"))
    File.binwrite(File.join(source, "slot", "Game.rxdata"), "seed-bytes")

    payload = copy_seed_saves(source, destination, manifest, "GAME-ID")
    raise "seed bytes changed during copy" unless File.binread(File.join(destination, "slot", "Game.rxdata")) == "seed-bytes"
    raise "seed copy was not made writable" unless File.writable?(File.join(destination, "slot", "Game.rxdata"))
    raise "seed manifest count mismatch" unless payload.fetch("saveArtifactCount") == 1
    raise "seed manifest was not written" unless File.file?(manifest)

    unsafe_source = File.join(root, "unsafe")
    FileUtils.mkdir_p(unsafe_source)
    File.symlink(File.join(source, "slot", "Game.rxdata"), File.join(unsafe_source, "Game.rxdata"))
    begin
      copy_seed_saves(unsafe_source, File.join(root, "unsafe-destination"), File.join(root, "unsafe.json"), "GAME-ID")
      raise "symlink seed fixture passed unexpectedly"
    rescue RuntimeError => error
      raise unless error.message.include?("cannot contain symlinks")
    end

    invalid_source = File.join(root, "invalid")
    FileUtils.mkdir_p(invalid_source)
    File.write(File.join(invalid_source, "notes.txt"), "not a save")
    begin
      copy_seed_saves(invalid_source, File.join(root, "invalid-destination"), File.join(root, "invalid.json"), "GAME-ID")
      raise "fixture without a save artifact passed unexpectedly"
    rescue RuntimeError => error
      raise unless error.message.include?("no recognized save artifact")
    end
  end
  puts "rpgmr_seed_save_copy self-test: PASS"
end

if ARGV == ["--self-test"]
  self_test
  exit 0
end

unless ARGV.length == 4
  warn "Usage: #{$PROGRAM_NAME} SOURCE_SAVE_ROOT ISOLATED_SAVE_ROOT MANIFEST_PATH GAME_ID"
  exit 2
end

begin
  copy_seed_saves(*ARGV)
rescue StandardError => error
  warn "Seed save copy failed: #{error.message}"
  exit 1
end
