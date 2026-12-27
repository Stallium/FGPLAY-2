#!/usr/bin/env python3
"""Link ABI3 fully-private MRI bindings; never install or run an application."""
from pathlib import Path
import argparse
import concurrent.futures
import hashlib
import json
import os
import plistlib
import subprocess
import sys

HERE = Path(__file__).resolve().parent
ABI = 3
# Minimum iOS of the binding frameworks; the app and the cores use the same.
IOS_DEPLOYMENT_TARGET = '16.0'
# What the app and its native host are built as (build-session-app.py): the
# device app is the delivery, the simulator app keeps the automation hooks.
APP_CONFIGURATION = {'iphoneos': 'Release', 'iphonesimulator': 'Release' if os.environ.get('RPGMR_RELEASE_SIMULATOR') == '1' else 'Debug'}
VERSIONS = ('18', '19', '31')
REQUIRED_ABIS = ('environmentIsolationABI', 'standardStreamsABI', 'workerSignalMaskABI',
                 'privateSignalDomainABI', 'privateTimeLocaleABI', 'cleanupCompletionABI',
                 'nativeWorkerJoinABI', 'privateDynamicLoaderABI')
OBJECT_KEYS = {
    'session-environment': 'environmentObjectSHA256',
    'session-stdio': 'standardStreamsObjectSHA256',
    'session-signal-mask': 'workerSignalMaskObjectSHA256',
    'session-dynamic-loader': 'privateDynamicLoaderObjectSHA256',
}
EXPORTS = ['rpgmr_get_binding', 'rpgmr_session_abi_version', 'rpgmr_dispose_native_tls',
           'rpgmr_session_cleanup_complete', 'rpgmr_session_set_gc_observer',
           'rpgmr_session_set_gc_observer_v2']
for family, operations in {
    'environment': ('initialize', 'destroy'), 'stdio': ('initialize', 'destroy'),
    'signals': ('initialize', 'enter', 'leave', 'disarm', 'finish', 'pending_workers'),
    'time': ('abi', 'initialize', 'destroy', 'ready', 'buffer_count'),
    'dynamic_loader': ('initialize', 'seal', 'destroy', 'state'),
}.items():
    EXPORTS.extend('rpgmr_session_' + family + '_' + operation for operation in operations)


def require(condition, message):
    if not condition:
        raise ValueError(message)


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def checked(path, expected):
    require(sha(path) == expected, 'SHA mismatch: ' + str(path))
    return path


def core_inputs(root, version, platform):
    r = json.loads((root / 'receipt.json').read_text())
    require(r['status'] == 'built' and version in r['results'] and
            r['originalsHashUnchanged'] and r['prototypeInputsUnchanged'], 'Incomplete core receipt')
    for key in REQUIRED_ABIS:
        require(r.get(key) == 1, 'ABI3 requires ' + key + '=1')
    require(r.get('platform') == platform, 'Core platform differs from requested bindings platform')
    require(r.get('openSSL') == 'none', 'Core built with OpenSSL; rebuild it from dependencies without OpenSSL')
    require(r.get('ruby18Scheduler') == 'cooperative', 'ABI3 requires cooperative Ruby18')
    cr = r['results'][version]
    core = checked(root / ('ruby' + version) / cr['coreTarget'], cr['coreSHA256'])
    ext = checked(Path(cr['staticExtensionArchive']), cr['staticExtensionSHA256'])
    objects = [root / 'session-zone.o']
    for unit, key in OBJECT_KEYS.items():
        objects.append(checked(root / (unit + '.o'), cr[key]))
    for key in ('privateTimeLocaleObjectSHA256', 'privateSignalDomainObjectSHA256'):
        expected = ({'session-time-interpose', 'session-time-zone', 'session-time-format', 'session-locale'}
                    if key == 'privateTimeLocaleObjectSHA256' else
                    {'session-signal-actions', 'session-signal-dispatch', 'session-signal-domain'})
        require(set(cr[key]) == expected, 'Incomplete or unknown private units: ' + key)
        objects.extend(checked(root / (unit + '.o'), digest) for unit, digest in cr[key].items())
    # Older pure-core receipts do not pin zone/dispose/setjmp objects separately.
    # Observe their hashes in this build receipt, and check them again after link.
    # Do not present these observations as original-build cryptographic pins.
    if version == '18':
        objects.append(root / 'session-zone18-dispose.o')
    if version != '31':
        objects.append(root / ('ruby' + version) / 'mkxp_setjmp_arm64.o')
    for name, digest in r['inputSHA256'].items():
        checked(root / 'inputs' / name, digest)
    return {'root': root, 'receipt': r, 'core': core, 'ext': ext, 'objects': objects}


def openssl_symbols(image):
    """Defined OpenSSL or Ruby/OpenSSL symbols in a linked image (none allowed)."""
    names = subprocess.check_output(['xcrun', 'nm', '-Uj', str(image)], text=True).split()
    prefixes = ('_OPENSSL_', '_SSL_', '_EVP_', '_CRYPTO_', '_ossl_', '_Init_openssl')
    return sorted({n for n in names if n.startswith(prefixes)})


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--snapshot', type=Path, required=True)
    parser.add_argument('--platform', choices=['iphonesimulator', 'iphoneos'], default='iphonesimulator')
    for version in VERSIONS:
        parser.add_argument('--mri' + version + '-build', type=Path, required=True)
    a = parser.parse_args()
    repo = HERE.parents[2]
    root = a.snapshot.resolve()
    eng = root / 'ThirdParty/mkxp-z-apple-mobile'
    deps = root / ('.build/ios-engine/Dependencies/build-' + a.platform + '-arm64')
    includes, lib = deps / 'include', deps / 'lib'
    product = root / ('HostProducts/' + APP_CONFIGURATION[a.platform] + '-' + a.platform)
    out = root / ('SessionFrameworks' if a.platform == 'iphonesimulator' else 'DeviceSessionFrameworks')
    # All rejection gates run before creating any output directory.
    cores = {v: core_inputs(getattr(a, 'mri' + v + '_build').resolve(), v, a.platform) for v in VERSIONS}
    host = product / 'RPGMRNativeHost.framework/RPGMRNativeHost'
    require(host.is_file(), 'Missing permanent host framework')
    require(not out.exists(), 'Bindings output must be new')
    sdk = subprocess.check_output(['xcrun', '--sdk', a.platform, '--show-sdk-path'], text=True).strip()
    sdk_version = subprocess.check_output(['xcrun', '--sdk', a.platform, '--show-sdk-version'], text=True).strip()
    for c in cores.values():
        require(c['receipt']['sdkVersion'] == sdk_version, 'Core and binding SDK versions differ')
    # Pin the SDK stubs explicitly; do not resolve an accidental cache -l name.
    system_libraries = [Path(sdk) / ('usr/lib/lib' + name + '.tbd') for name in ('z', 'iconv', 'resolv')]
    require(all(p.is_file() for p in system_libraries), 'Missing SDK system library stubs')
    input_paths = {Path(__file__).resolve(), host}
    input_paths.update(system_libraries)
    for c in cores.values():
        input_paths.update([c['root'] / 'receipt.json', c['core'], c['ext']] + c['objects'])
        input_paths.update(p for p in (c['root'] / 'inputs').rglob('*') if p.is_file())
    for directory in ('binding', 'src'):
        input_paths.update(p for p in (eng / directory).rglob('*') if p.is_file())
    for directory in (includes, root / ('.build/ios-engine/ANGLE/' + a.platform + '/include'),
                      root / 'Sources/IOSMobileHost/shims'):
        input_paths.update(p for p in directory.rglob('*') if p.is_file())
    before = {str(p): sha(p) for p in sorted(input_paths)}
    target = 'arm64-apple-ios' + IOS_DEPLOYMENT_TARGET + ('-simulator' if a.platform == 'iphonesimulator' else '')
    fingerprint = hashlib.sha256(json.dumps(before, sort_keys=True).encode()).hexdigest()
    revision = subprocess.check_output(['git', '-C', str(repo / 'ThirdParty/mkxp-z-apple-mobile'), 'rev-parse', 'HEAD'], text=True).strip()
    out.mkdir()
    receipt = {'schema': 1, 'status': 'building', 'bindingABI': ABI, 'platform': a.platform,
               'experimentalOnly': True, 'appBuilt': False, 'installed': False,
               'inputSHA256': before, 'fingerprint': fingerprint, 'results': {},
               'sdk': sdk, 'sdkVersion': sdk_version,
               'compiler': subprocess.check_output(['xcrun', 'clang++', '--version'], text=True),
               'limits': 'Compile/link only. No VM execution, engine lifecycle or gameplay acceptance. Zone/dispose/setjmp hashes observed before link; historical receipts do not pin them.'}
    (out / 'binding-fingerprint.txt').write_text(fingerprint + '\n')
    try:
        for v, c in cores.items():
            name = 'RPGMRRuby' + v
            dest, obj = out / (name + '.framework'), out / ('objects' + v)
            dest.mkdir(); obj.mkdir()
            major, minor = ('3', '1') if v == '31' else ('1', v[1])
            rubyinc = c['root'] / 'ruby18' if v == '18' else includes / ('ruby' + v)
            search = [rubyinc, eng] + [eng / 'src' / s for s in ('', 'audio', 'crypto', 'display', 'display/gl', 'display/libnsgif', 'etc', 'filesystem', 'input', 'net', 'system', 'theoraplay', 'util')] + [eng / s for s in ('binding', 'shader')] + [includes / s for s in ('', 'SDL2', 'pixman-1', 'uchardet', 'freetype2')] + [root / ('.build/ios-engine/ANGLE/' + a.platform + '/include'), root / 'Sources/IOSMobileHost/shims']
            if v == '18':
                search.remove(rubyinc); search.append(rubyinc)
            flags = ['xcrun', 'clang++', '-target', target, '-isysroot', sdk, '-std=c++14', '-fdeclspec', '-O2', '-fvisibility=hidden', '-Wno-compound-token-split-by-macro', '-Wno-deprecated-register'] + ['-I' + str(p) for p in search]
            defines = ['MKXPZ_BUILD_XCODE', 'MKXPZ_ALCDEVICE=ALCdevice', 'MKXPZ_VERSION="1.0.0"', 'MKXPZ_GIT_HASH="ios"', 'MKXPZ_RUBY_VERSION="' + major + '.' + minor + '"', 'MKXPZ_RUBY_VERSION_MAJOR=' + major, 'MKXPZ_RUBY_VERSION_MINOR=' + minor, 'GLES2_HEADER', 'MKXPZ_HAS_ANGLE', 'HAVE_CONFIG_H', 'RPGMR_NATIVE_BINDING_SOURCE_FINGERPRINT="' + fingerprint + '"', 'RPGMR_NATIVE_ENGINE_COMMIT="' + revision + '"']
            defines += ['MKXPZ_HAVE_SYNTAX_TRANSFORM_PATCHES'] if v == '31' else []
            defines += ['RPGMR_SESSION_COOPERATIVE_THREADS'] if v == '18' else []
            flags += ['-D' + d for d in defines]
            wrapper = obj / 'wrapper.cpp'
            wrapper.write_text('#include "binding.h"\nextern ScriptBinding *scriptBinding;\nextern "C" __attribute__((visibility("default"))) ScriptBinding *rpgmr_get_binding(){return scriptBinding;}\nextern "C" __attribute__((visibility("default"))) unsigned rpgmr_session_abi_version(){return 3;}\n')
            sources = sorted(eng.glob('binding/*.cpp')) + [wrapper]
            require(len({p.stem for p in sources}) == len(sources), 'Colliding binding object names')
            def compile_source(p):
                output = obj / (p.stem + '.o')
                with (obj / (p.stem + '.log')).open('w') as log:
                    subprocess.run(flags + ['-c', str(p), '-o', str(output)], stdout=log, stderr=subprocess.STDOUT, check=True)
                return output
            with concurrent.futures.ThreadPoolExecutor(max_workers=3) as pool:
                objects = list(pool.map(compile_source, sources))
            exports = EXPORTS
            export_file = obj / 'exports.txt'
            export_file.write_text(''.join('_' + x + '\n' for x in exports))
            args = ['xcrun', 'clang++', '-target', target, '-isysroot', sdk, '-dynamiclib', '-Wl,-install_name,@rpath/' + name + '.framework/' + name, '-Wl,-exported_symbols_list,' + str(export_file), '-Wl,-force_load,' + str(c['core'])] + [str(p) for p in c['objects'] + objects] + [str(c['ext'])] + [str(p) for p in system_libraries] + ['-framework', 'CoreFoundation', '-F' + str(product), '-framework', 'RPGMRNativeHost', '-o', str(dest / name)]
            result = receipt['results'][v] = {'compileFlags': flags, 'linkArguments': args, 'exports': exports, 'gates': {}}
            with (out / (v + '-link.log')).open('w') as log:
                subprocess.run(args, stdout=log, stderr=subprocess.STDOUT, check=True)
            leaked = openssl_symbols(dest / name)
            require(not leaked, name + ' contains OpenSSL symbols: ' + ', '.join(leaked[:5]))
            for gate in ['environment', 'stdio', 'signal-mask', 'signal-domain', 'time', 'dynamic-loader']:
                gate_script = c['root'] / ('inputs/verify-' + gate + '-link.py')
                gate_receipt = out / (v + '-' + gate + '-link.json')
                subprocess.run([sys.executable, str(gate_script), str(dest / name), '--receipt', str(gate_receipt)], check=True)
                result['gates'][gate] = sha(gate_receipt)
            (dest / 'Info.plist').write_bytes(plistlib.dumps({'CFBundleExecutable': name, 'CFBundleIdentifier': 'com.alvarito.rpgmr.prototype.ruby' + v, 'CFBundleName': name, 'CFBundlePackageType': 'FMWK', 'CFBundleVersion': '1', 'CFBundleShortVersionString': '0.0.1', 'MinimumOSVersion': IOS_DEPLOYMENT_TARGET, 'CFBundleSupportedPlatforms': ['iPhoneSimulator' if a.platform == 'iphonesimulator' else 'iPhoneOS']}))
            result['sha256'] = sha(dest / name)
            print(v, result['sha256'], flush=True)
        receipt['status'] = 'built'
    except Exception as e:
        receipt['status'], receipt['error'] = 'failed', str(e)
        raise
    finally:
        receipt['inputsUnchanged'] = all(p.is_file() and sha(p) == before[str(p)] for p in input_paths)
        if not receipt['inputsUnchanged']:
            receipt['status'] = 'failed-input-mutation'
        (out / 'receipt.json').write_text(json.dumps(receipt, indent=2) + '\n')
    require(receipt['inputsUnchanged'], 'Binding inputs changed during build')


if __name__ == '__main__':
    main()
