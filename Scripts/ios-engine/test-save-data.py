#!/usr/bin/env python3
"""save_data / load_data of both engines: the real functions, compiled into a small Ruby extension.

A save that cannot be completed must leave the previous one untouched, and a file the game
has just saved must be readable by its full path.

    Scripts/ios-engine/test-save-data.py --workdir <new folder> [--ref <git ref of the engines>]
"""
import argparse
import json
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ENGINES = ["mkxp-z-apple-mobile", "mkxp-z"]
RUBY = Path("/opt/homebrew/opt/ruby/bin/ruby")

HOST = r'''
#include <ruby.h>
#include <ruby/encoding.h>
#include <cerrno>
#include <string>
#define RAPI_FULL 340
#define RAPI_MAJOR 3
#define RB_METHOD(name) static VALUE name(int argc, VALUE *argv, VALUE self)
#define RB_METHOD_GUARD(name) RB_METHOD(name)
#define RB_METHOD_GUARD_END
#define RB_UNUSED_PARAM (void)self
#define ARRAY_SIZE(values) (sizeof(values) / sizeof(values[0]))
#define RB_ARG_END
#define rb_get_args(argc, argv, format, first, second) rb_scan_args(argc, argv, "2", first, second)
static inline void rb_bool_arg(VALUE value, bool *out) { *out = RTEST(value); }
/* The engine's own search (archives and the game's folders) is not part of this test. */
static VALUE kernelLoadDataInt(const char *filename, bool, bool) {
    errno = ENOENT;
    rb_sys_fail(filename);
    return Qnil;
}
%s
static VALUE keyBindingsPath(VALUE, VALUE folder) {
    char path[1024];
    buildPath(StringValueCStr(folder), 1, path, sizeof(path));
    return rb_str_new_cstr(path);
}
extern "C" void Init_save_data_test() {
    VALUE module = rb_define_module("EngineFiles");
    rb_define_module_function(module, "save_data", RUBY_METHOD_FUNC(kernelSaveData), -1);
    rb_define_module_function(module, "load_data", RUBY_METHOD_FUNC(kernelLoadData), -1);
    rb_define_module_function(module, "key_bindings", RUBY_METHOD_FUNC(keyBindingsPath), 1);
}
'''

CHECKS = r'''
require ARGV[0]
require 'fileutils'
WORK = ARGV[1]
FileUtils.mkdir_p(WORK)
$failures = 0
def check(name, value, expected = true)
  ok = value == expected
  $failures += 1 unless ok
  puts "#{ok ? 'ok  ' : 'FAIL'} #{name}#{ok ? '' : " (#{value.inspect[0, 60]} instead of #{expected.inspect[0, 60]})"}"
end
def failure
  yield
  nil
rescue SystemCallError, TypeError, ArgumentError => e
  e.class
end
def read(path) = File.binread(path)
def leftovers = Dir.entries(WORK).select { |name| name.include?('tmp') }
class Broken
  def marshal_dump = raise(TypeError, 'no')
end

save = File.join(WORK, 'Save01.rxdata')
check 'save_data returns nil', EngineFiles.save_data(%w[a b], save), nil
check 'the file is what Marshal writes', read(save), Marshal.dump(%w[a b])
check 'a new save has normal permissions', format('%o', File.stat(save).mode & 0o777), format('%o', 0o666 & ~File.umask)
check 'load_data reads it by its full path', failure { @loaded = EngineFiles.load_data(save) } || @loaded, %w[a b]
check 'load_data raw returns its bytes', failure { @raw = EngineFiles.load_data(save, true) } || @raw, Marshal.dump(%w[a b])
check 'load_data of a missing file', failure { EngineFiles.load_data(File.join(WORK, 'no.rxdata')) }, Errno::ENOENT
check 'load_data of a folder', !failure { EngineFiles.load_data(WORK) }.nil?

before = read(save)
check 'an object that cannot be saved', failure { EngineFiles.save_data([1, Broken.new], save) }, TypeError
check 'keeps the previous save', read(save), before
check 'a Proc', failure { EngineFiles.save_data(proc {}, save) }, TypeError
check 'keeps the previous save too', read(save), before

# No room: the process may not write files over 4 KB.
pid = fork do
  Signal.trap('XFSZ', 'IGNORE')
  Process.setrlimit(Process::RLIMIT_FSIZE, 4096)
  exit!(failure { EngineFiles.save_data('x' * 200_000, save) } == Errno::EFBIG ? 0 : 1)
end
Process.wait(pid)
check 'no room raises the error', $?.exitstatus, 0
check 'no room keeps the previous save', read(save), before
check 'nothing is left behind', leftovers, []

File.chmod(0o600, save)
EngineFiles.save_data(3, save)
check 'the permissions stay', format('%o', File.stat(save).mode & 0o777), '600'
File.chmod(0o400, save)
check 'a read-only save raises', failure { EngineFiles.save_data(4, save) }, Errno::EACCES
check 'and stays', read(save), Marshal.dump(3)
File.chmod(0o600, save)

real = File.join(WORK, 'real'); FileUtils.mkdir_p(real)
link = File.join(WORK, 'Game.rxdata')
File.binwrite(File.join(real, 'Game.rxdata'), 'old')
File.symlink(File.join(real, 'Game.rxdata'), link)
EngineFiles.save_data(5, link)
check 'a linked save stays linked', File.symlink?(link)
check 'and the real file gets the save', read(File.join(real, 'Game.rxdata')), Marshal.dump(5)
broken_link = File.join(WORK, 'Other.rxdata')
File.symlink(File.join(real, 'Other.rxdata'), broken_link)
EngineFiles.save_data(6, broken_link)
check 'a link to a file that is not there yet', File.symlink?(broken_link) && read(File.join(real, 'Other.rxdata')), Marshal.dump(6)

check 'a missing folder', failure { EngineFiles.save_data(1, File.join(WORK, 'no', 'Save.rxdata')) }, Errno::ENOENT
check 'a folder with that name', failure { EngineFiles.save_data(1, real) }, Errno::EISDIR
check 'a name with a zero byte', failure { EngineFiles.save_data(1, "a\0b") }, ArgumentError

Dir.chdir(WORK) do
  EngineFiles.save_data(7, 'Relative.rxdata')
  check 'a bare name', read('Relative.rxdata'), Marshal.dump(7)
  EngineFiles.save_data(8, 'Partida ñandú.rxdata')
  check 'a name with accents', read('Partida ñandú.rxdata'), Marshal.dump(8)
end
long = File.join(WORK, 'L' * 250 + '.dat')
EngineFiles.save_data(9, long)
check 'the longest name', read(long), Marshal.dump(9)

locked = File.join(WORK, 'locked'); FileUtils.mkdir_p(locked)
inside = File.join(locked, 'Save.rxdata')
File.binwrite(inside, 'old')
File.chmod(0o500, locked)
EngineFiles.save_data(10, inside)
check 'a folder that takes no new files', read(inside), Marshal.dump(10)
File.chmod(0o700, locked)

# A save interrupted half way leaves its unfinished file: the next one replaces it.
File.binwrite(File.join(WORK, '.Save01.rxdata.fgplay-tmp'), 'x' * 100)
EngineFiles.save_data(11, save)
check 'after an interrupted save', read(save), Marshal.dump(11)
check 'nothing is left behind at the end', leftovers, []

# The player's keys are kept inside the save folder, not beside it.
check 'key bindings', EngineFiles.key_bindings('/x/UserData'), '/x/UserData/keybindings.mkxp1'
check 'key bindings with a final separator', EngineFiles.key_bindings('/x/UserData/'), '/x/UserData/keybindings.mkxp1'
puts "SAVE-DATA #{$failures.zero? ? 'PASS' : 'FAIL'} (#{$failures} failed)"
exit($failures.zero? ? 0 : 1)
'''


def functions(text):
    """load_data (with its helper, if it has one) and save_data."""
    helper = ""
    start = text.find("static VALUE loadFileOnDisk(")
    if start >= 0:
        helper = text[start:text.index("\n}\n", start) + 3]
    start = text.index("RB_METHOD_GUARD(kernelLoadData)")
    save = text.index("RB_METHOD(kernelSaveData) {", start)
    return helper + text[start:text.index("\n}\n", save) + 3]


def key_bindings(text):
    start = text.index("static void buildPath(")
    return text[start:text.index("\n}\n", start) + 3]


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--workdir", type=Path, required=True)
    parser.add_argument("--ref", help="check the engines as they were in this git ref")
    args = parser.parse_args()
    out = args.workdir.resolve()
    out.mkdir(parents=True)
    config = json.loads(subprocess.check_output(
        [str(RUBY), "-rrbconfig", "-rjson", "-e",
         'puts JSON.generate(RbConfig::CONFIG.slice("rubyhdrdir", "rubyarchhdrdir"))'], text=True))
    failed = False
    for engine in ENGINES:
        folder = out / engine
        folder.mkdir()
        repository = ROOT / "ThirdParty" / engine

        def source(name):
            if not args.ref:
                path = repository / name
                return path.read_text() if path.exists() else ""
            shown = subprocess.run(["git", "-C", str(repository), "show", f"{args.ref}:{name}"],
                                   capture_output=True, text=True)
            return shown.stdout if shown.returncode == 0 else ""

        binding = source("binding/filesystem-binding.cpp")
        (folder / "save-file.h").write_text(source("binding/save-file.h"))
        (folder / "test.cpp").write_text(HOST.replace(
            "%s", '#include "save-file.h"\n' + functions(binding) + key_bindings(source("src/input/keybindings.cpp"))))
        (folder / "checks.rb").write_text(CHECKS)
        bundle = folder / "save_data_test.bundle"
        subprocess.run(["xcrun", "clang++", "-std=c++17", "-O1", "-g", "-Wall", "-Wextra", "-Wno-unused-parameter",
                        "-Wno-unused-function", "-fsanitize=undefined", "-fno-sanitize-recover=undefined",
                        "-I" + str(folder), "-isystem", config["rubyhdrdir"], "-isystem", config["rubyarchhdrdir"],
                        "-bundle", "-undefined", "dynamic_lookup", str(folder / "test.cpp"), "-o", str(bundle)],
                       check=True)
        print(f"== {engine}")
        failed |= subprocess.run([str(RUBY), str(folder / "checks.rb"), str(bundle), str(folder / "work")]).returncode != 0
    raise SystemExit(1 if failed else 0)


if __name__ == "__main__":
    main()
