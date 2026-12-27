#!/usr/bin/env python3
"""Movie playback of the Mac engine: teardown when a movie is skipped, bounded
waits for damaged files and the check that refuses anything but Ogg.

Compiles the real AudioQueue, Movie and MovieOpenHandler of
ThirdParty/mkxp-z/src/display/graphics.cpp against small stubs and runs every
case in its own process, plain and with the address sanitizer.
Usage: test-mac-movie.py --workdir <new folder> [--source graphics.cpp]
"""
import argparse, importlib.util, re, shutil, subprocess, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ENGINE = ROOT / 'ThirdParty/mkxp-z/src'
FIXTURE = ROOT / 'Tests/Fixtures/NativeMovieLifetime/mac_movie.cpp'
CASES = ['skip-with-one-queued-packet', 'skip-with-many-queued-packets',
         'skip-while-audio-thread-runs', 'audio-only-file', 'damaged-header',
         'decoder-never-ready', 'header-without-frames',
         'closing-the-game-while-loading', 'only-ogg-contents-are-opened',
         'every-audio-packet-is-played']
spec = importlib.util.spec_from_file_location('extractor', ROOT / 'Scripts/ios-engine/test-resource-disposal.py')
extractor = importlib.util.module_from_spec(spec)
spec.loader.exec_module(extractor)


def extract(source):
    """The movie code between its first define and the handler, minus the rest."""
    constants = re.findall(r'^#define (?:DEF_MAX_VIDEO_FRAMES|VIDEO_DELAY|MOVIE_\w+|AUDIO_BUFFER_LEN_MS) .*$', source, re.M)
    for header, name in (('audio/alstream.h', 'STREAM_BUFS'), ('audio/al-util.h', 'AUDIO_SLEEP')):
        constants += re.findall(r'^#define ' + name + r' \d+$', (ENGINE / header).read_text(), re.M)
    parts = [extractor.function(source, 'typedef struct AudioQueue') + ' AudioQueue;',
             extractor.function(source, 'static long readMovie(THEORAPLAY_Io *io, void *buf, long buflen)'),
             extractor.function(source, 'static void closeMovie(THEORAPLAY_Io *io)'),
             extractor.function(source, 'struct Movie\n') + ';',
             extractor.function(source, 'struct MovieOpenHandler : FileSystem::OpenHandler') + ';']
    return '\n'.join(constants) + '\n\n' + '\n\n'.join(parts) + '\n'


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--workdir', type=Path, required=True)
    parser.add_argument('--source', type=Path, default=ENGINE / 'display/graphics.cpp')
    args = parser.parse_args()
    work = args.workdir.resolve()
    work.mkdir(parents=True)
    (work / 'mac_movie.inc').write_text(extract(args.source.read_text()))
    shutil.copy2(ENGINE / 'theoraplay/theoraplay.h', work / 'theoraplay.h')
    failures = 0
    for mode, flags in (('plain', []), ('asan', ['-fsanitize=address,undefined', '-fno-sanitize-recover=all'])):
        binary = work / ('mac-movie-' + mode)
        build = subprocess.run(['xcrun', 'clang++', '-std=c++14', '-O1', '-g', '-Wall', '-Wno-unused-function',
                                '-pthread', *flags, '-I', str(work), str(FIXTURE), '-o', str(binary)],
                               capture_output=True, text=True, timeout=120)
        if build.returncode:
            print(build.stderr)
            return 1
        for case in CASES:
            try:
                run = subprocess.run([str(binary), case], capture_output=True, text=True, timeout=10)
                passed = run.returncode == 0 and run.stdout == 'PASS\n'
                detail = (run.stderr.strip().splitlines() or ['exit %d' % run.returncode])[0]
            except subprocess.TimeoutExpired:
                passed, detail = False, 'never returned'
            failures += not passed
            print('%s %s %s' % ('PASS' if passed else 'FAIL', mode, case) + ('' if passed else ': ' + detail), flush=True)
    print('%d failures' % failures)
    return 1 if failures else 0


if __name__ == '__main__':
    sys.exit(main())
