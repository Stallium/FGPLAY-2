#!/usr/bin/env python3
"""Extract real deferred-quit bodies; test them in bounded native CLI children."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[2]
FIXTURES = ROOT / 'Tests/Fixtures/NativeSessionQuit'


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def function(text, name):
    match = re.search(r'(?m)^(?:static )?(?:void|int) ' + name + r'\([^\n]*\)\s*\{', text)
    if not match:
        raise ValueError('Missing function ' + name)
    start, opening = match.start(), text.index('{', match.start())
    token = re.compile(r'//[^\n]*|/\*[\s\S]*?\*/|"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'|[{}]')
    depth = 0
    for item in token.finditer(text, opening):
        if item.group() == '{':
            depth += 1
        elif item.group() == '}':
            depth -= 1
            if depth == 0:
                return text[start:item.end()]
    raise ValueError('Unclosed function ' + name)


def generate(bridge, event):
    bodies = [function(bridge, name) for name in
              ('closeKeyboardAndPostQuit', 'mkxp_requestTerminate', 'mkxp_isTerminationReady')]
    names = sorted(set(re.findall(r'\bs_\w+', '\n'.join(bodies))))
    declarations = []
    for name in names:
        match = re.search(r'(?m)^static [^\n;]*\b' + name + r'\b[^\n;]*;', bridge)
        if not match:
            raise ValueError('Missing state declaration ' + name)
        declarations.append(match.group())
    reset = function(bridge, 'mkxp_resetSessionState')
    reset_prefix = reset[reset.index('{')+1:reset.index('    s_directPointerEnabled.store')]
    # The reset also clears telemetry state that the termination boundary does
    # not depend on; keep only statements over the state this fixture declares.
    reset_prefix = '\n'.join(line for line in reset_prefix.split('\n')
                              if set(re.findall(r'\bs_\w+', line)) <= set(names))
    reset_terminate = re.search(r's_terminateRequested\.store\(false, std::memory_order_release\);', reset).group()
    reset_adapter = 'static void fixture_reset_termination_boundary() {' + reset_prefix + reset_terminate + '\n}'
    loop = re.search(r'while \(true\)\s*\{([\s\S]*?const int waitRc[\s\S]*?;)', event)
    if not loop or 'mkxp_isTerminationReady()' not in loop.group(1):
        raise ValueError('Missing event-loop readiness/wait prefix')
    event_adapter = '''static void fixture_eventloop_probe() {
    SDL_Event event{}; bool cursorInWindow=false, terminate=false; SDL_Rect gameScreen{};
    while (true) {''' + loop.group(1) + '\n(void)waitRc; (void)terminate; break;\n}\n}'
    payload = '\n'.join(declarations + bodies + [reset_adapter, event_adapter])
    if re.search(r'\b(?:malloc|calloc|realloc|free|new|delete)\s*\(', '\n'.join(bodies)):
        raise ValueError('Unexpected heap payload operation')
    negative, count = re.subn(r'    if \(epoch (?:== 0 \|\| epoch )?!= s_sessionCallbackEpoch\)\n        return;\n', '', bodies[0])
    if count != 4:
        raise ValueError('Expected four callback epoch guards, got ' + str(count))
    return payload, payload.replace(bodies[0], negative), {'stateDeclarations': names, 'removedNegativeGuards': count,
        'resetAdapter': 'Exact lock/epoch/ready prefix and exact terminate=false store; other reset dependencies omitted',
        'eventAdapter': 'Exact while prefix through native wait expression; remaining SDL event dispatch omitted',
        'dependencies': 'SDL, UIKit/dispatch, observers, lifecycle, cursor and presentation dependency stubs'}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--workdir', type=Path, required=True)
    args = parser.parse_args()
    out = args.workdir.resolve()
    if out.exists():
        raise ValueError('New output directory required')
    out.mkdir(parents=True)
    files = [ROOT / 'ThirdParty/mkxp-z-apple-mobile/src' / name for name in
             ('app_bridge.cpp', 'app_bridge.h', 'eventthread.cpp')]
    files += [FIXTURES / name for name in ('prelude.h', 'cases.cpp', 'README.md')]
    files += [Path(__file__).resolve()]
    before = {str(p): sha(p) for p in files}
    frozen = out / 'frozen'; frozen.mkdir()
    for p in files:
        shutil.copy2(p, frozen / p.name)
    payload, negative, limits = generate((frozen / 'app_bridge.cpp').read_text(), (frozen / 'eventthread.cpp').read_text())
    receipt = {'status': 'running', 'inputs': before, 'limits': limits, 'results': [], 'commands': []}
    (out / 'receipt.json').write_text(json.dumps(receipt, indent=2) + '\n')
    ios_cases = ['queued-stale', 'valid-queued', 'same-session-presentation', 'main-immediate', 'idempotent',
                 'ready-reset', 'reentrant-request', 'reentrant-keyboard', 'reentrant-stop', 'reentrant-event-stage',
                 'concurrent-reset', 'epoch-exhaustion', 'eventloop-ready', 'eventloop-timeout']

    def run(command, log, expected=0, text_required=None):
        receipt['commands'].append(command)
        started = time.monotonic()
        try:
            result = subprocess.run(command, capture_output=True, text=True, timeout=15)
            output = result.stdout + result.stderr
            code = result.returncode
        except subprocess.TimeoutExpired as error:
            output = str(error); code = 'timeout'
        log.write_text(output)
        passed = code == expected and (text_required is None or text_required in output)
        receipt['results'].append({'name': log.stem, 'command': command, 'exit': code, 'expectedExit': expected,
                                   'seconds': time.monotonic()-started, 'pass': passed, 'log': str(log)})
        if not passed:
            raise RuntimeError('Failed ' + str(log))

    try:
        for mode, flags in [('plain', []), ('asan-ubsan', ['-fsanitize=address,undefined']),
                            ('tsan', ['-fsanitize=thread'])]:
            for platform in ([1, 0] if mode != 'tsan' else [1]):
                directory = out / (mode + ('-ios' if platform else '-desktop')); directory.mkdir()
                (directory / 'production.inc').write_text(payload)
                binary = directory / 'fixture'
                command = ['xcrun', 'clang++', '-std=c++14', '-O1', '-g', '-Wall', '-Wextra', '-Werror',
                           '-Wno-unused-function', '-Wno-unused-variable', '-pthread', '-fno-omit-frame-pointer',
                           '-UTARGET_OS_IPHONE', '-DTARGET_OS_IPHONE=' + str(platform), '-I' + str(directory), '-I' + str(frozen),
                           str(frozen / 'cases.cpp'), '-o', str(binary)] + flags
                run(command, directory / 'compile.log')
                for case in (ios_cases if platform else ['desktop-immediate']):
                    run([str(binary), case], directory / (case + '.log'), text_required='PASS ' + case)
        directory = out / 'negative-unfenced-reconstructed'; directory.mkdir()
        (directory / 'production.inc').write_text(negative)
        binary = directory / 'fixture'
        run(['xcrun', 'clang++', '-std=c++14', '-O1', '-Wall', '-Wextra', '-Werror', '-Wno-unused-function',
             '-Wno-unused-variable', '-pthread', '-UTARGET_OS_IPHONE', '-DTARGET_OS_IPHONE=1', '-I' + str(directory), '-I' + str(frozen),
             str(frozen / 'cases.cpp'), '-o', str(binary)], directory / 'compile.log')
        run([str(binary), 'queued-stale'], directory / 'queued-stale.log', expected=1,
            text_required='FAIL obsolete callback affected new session')
        receipt['status'] = 'pass'
    except Exception as error:
        receipt['status'] = 'fail'; receipt['error'] = str(error)
    receipt['inputsAfter'] = {str(p): sha(p) for p in files}
    receipt['inputsUnchanged'] = receipt['inputsAfter'] == before
    receipt['frozenHashes'] = {str(p.relative_to(out)): sha(p) for p in frozen.iterdir()}
    receipt['products'] = {str(p.relative_to(out)): sha(p) for p in out.rglob('fixture')}
    if not receipt['inputsUnchanged']:
        receipt['status'] = 'fail'; receipt['error'] = 'Source identity changed during cohort'
    (out / 'receipt.json').write_text(json.dumps(receipt, indent=2) + '\n')
    print(json.dumps({'status': receipt['status'], 'results': len(receipt['results']), 'receipt': str(out / 'receipt.json')}))
    return 0 if receipt['status'] == 'pass' else 1


if __name__ == '__main__':
    sys.exit(main())
