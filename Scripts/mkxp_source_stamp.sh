#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCE_ROOT="${1:-$ROOT_DIR/ThirdParty/mkxp-z}"

if [[ ! -d "$SOURCE_ROOT" ]]; then
  echo "mkxp-z source tree not found: $SOURCE_ROOT" >&2
  exit 1
fi

ruby -rdigest -e '
  root = File.expand_path(ARGV.fetch(0))
  entries = Dir.chdir(root) do
    Dir.glob("**/*", File::FNM_DOTMATCH).select do |path|
      next false unless File.file?(path) || File.symlink?(path)
      next false if path == ".git"
      next false if path.start_with?(".git/")
      next false if path.include?("/.git/")
      next false if path.start_with?("build/")
      next false if path.include?("/build/")
      next false if path.start_with?("DerivedData/")
      next false if path.include?("/DerivedData/")
      next false if path.end_with?(".DS_Store")
      true
    end.sort
  end

  digest = Digest::SHA256.new
  digest << "mkxp-source-stamp-v2\0"
  entries.each do |relative_path|
    stat = File.lstat(File.join(root, relative_path))
    digest << relative_path << "\0"
    digest << (stat.symlink? ? "link" : "file") << "\0"
    digest << format("%o", stat.mode & 0o111) << "\0"
    digest << if stat.symlink?
                File.readlink(File.join(root, relative_path))
              else
                File.binread(File.join(root, relative_path))
              end
    digest << "\0"
  end
  puts "v2-#{digest.hexdigest}"
' "$SOURCE_ROOT"
