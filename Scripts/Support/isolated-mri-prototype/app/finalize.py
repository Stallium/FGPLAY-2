#!/usr/bin/env python3
"""Package a new unsigned ABI3 audit app from matching, frozen build receipts.

No historical identity template, signing, installation or execution. The input
app is never modified. A fresh output directory contains the app and receipt.
"""
import argparse
import ctypes
import os
import hashlib
import json
from pathlib import Path
import plistlib
import re
import shutil
import struct
import tempfile

VERSIONS = ('18', '19', '31')
BUNDLE_ID = 'com.alvarito.fgplay2.sessionaudit'
BUNDLE_NAMES = {BUNDLE_ID: 'RPGMR Session Audit',
                'com.alvarito.fgplay2.ios': 'FGplay 2'}
GATES = {'environment', 'stdio', 'signal-mask', 'signal-domain', 'time', 'dynamic-loader'}
EXPERIMENTAL_CAPABILITY = 'ios_isolated_ruby_sessions_v1'
# The device app is what players receive; the simulator app keeps the hooks the
# tests drive it with (build-session-app.py builds them so).
APP_CONFIGURATION = {'iphoneos': 'Release', 'iphonesimulator': 'Release' if os.environ.get('RPGMR_RELEASE_SIMULATOR') == '1' else 'Debug'}
# Names of the DEBUG-only hooks: none may be in a delivery.
TEST_HOOKS = (b'RPGMR_IOS_AUTOMATION', b'RPGMR_IOS_FIXTURE', b'RPGMR_SESSION_TEST_DIAGNOSTICS', b'RPGMR_IOS_IMPORTED_GAMES_ROOT', b'RPGMR_IOS_ARTWORK_STORAGE_ROOT', b'RPGMR_FRAME_TRACE_LIMIT')


def require(condition, message):
    if not condition:
        raise ValueError(message)


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def digest(mapping):
    return hashlib.sha256(json.dumps(mapping, sort_keys=True).encode()).hexdigest()


def sha_value(value):
    return isinstance(value, str) and re.fullmatch(r'[0-9a-f]{64}', value) is not None


def verify_files(files):
    require(isinstance(files, dict) and bool(files), 'Missing input manifest')
    for name, expected in files.items():
        path = Path(name)
        require(path.is_absolute() and sha_value(expected), 'Invalid input hash: ' + name)
        require(path.is_file() and sha(path) == expected, 'Changed input: ' + name)


def tree_files(root):
    require(root.is_dir() and not root.is_symlink(), 'Missing or symlinked bundle directory: ' + str(root))
    result = {}
    for path in sorted(root.rglob('*')):
        require(not path.is_symlink(), 'Symlinks are unsupported in this audit bundle: ' + str(path))
        if path.is_file():
            result[str(path.relative_to(root))] = sha(path)
    return result



SOURCE_DIRECTORIES = ('Sources', 'Resources', 'MacResources', 'IOSResources',
                      'ThirdParty', 'Scripts', 'Licenses', 'Tests')
SOURCE_EXCLUSIONS = {'.git', '__pycache__', '.DS_Store', 'output', '.build', 'build-products'}


def snapshot_files(snapshot):
    paths = set()
    for directory in SOURCE_DIRECTORIES:
        require(not (snapshot / directory).is_symlink(), 'Symlinked source root: ' + directory)
        for base, directories, files in os.walk(snapshot / directory, followlinks=False):
            directories[:] = [name for name in directories if name not in SOURCE_EXCLUSIONS]
            for name in directories + files:
                if name not in SOURCE_EXCLUSIONS:
                    require(not (Path(base) / name).is_symlink(), 'Symlink in source manifest')
            paths.update(Path(base) / name for name in files if name not in SOURCE_EXCLUSIONS)
    for name in ('project.yml', 'project.json', 'THIRD_PARTY_NOTICES.md',
                 'prototype-prepare-receipt.json', 'FGplay.xcodeproj/project.pbxproj'):
        path = snapshot / name
        require(not path.is_symlink(), 'Symlinked source file: ' + name)
        if path.is_file():
            paths.add(path)
    project = snapshot / 'FGplay.xcodeproj'
    require(not project.is_symlink(), 'Symlinked Xcode project root')
    for path in project.rglob('*.xcscheme'):
        if not any(part in SOURCE_EXCLUSIONS for part in path.relative_to(snapshot).parts):
            require(not path.is_symlink(), 'Symlinked scheme')
            paths.add(path)
    return {str(path): sha(path) for path in sorted(paths)}


def publish_exclusive(stage, output):
    # Darwin's atomic no-replace rename closes the exists()/rename race, even
    # when a competing publisher creates an empty destination directory.
    library = ctypes.CDLL(None, use_errno=True)
    rename = library.renamex_np
    rename.argtypes = (ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint)
    rename.restype = ctypes.c_int
    if rename(os.fsencode(stage), os.fsencode(output), 0x00000004):  # RENAME_EXCL
        error = ctypes.get_errno()
        raise OSError(error, os.strerror(error), str(output))


def checked_file(root, relative):
    path = (root / relative).resolve()
    require(root in path.parents, 'Path escapes snapshot: ' + relative)
    require(path.is_file(), 'Missing file: ' + str(path))
    return path


def macho_platform(path, platform):
    """Read only the arm64 Mach-O load commands; never load a native image."""
    data = path.read_bytes()
    require(len(data) >= 32, 'Truncated Mach-O: ' + str(path))
    magic, cpu, _, _, commands, commands_size, _, _ = struct.unpack_from('<8I', data)
    require(magic == 0xfeedfacf and cpu == 0x100000c, 'Expected thin arm64 Mach-O: ' + str(path))
    end = 32 + commands_size
    require(end <= len(data), 'Truncated load commands: ' + str(path))
    offset, platforms = 32, []
    for _ in range(commands):
        require(offset + 8 <= end, 'Truncated load command header')
        command, size = struct.unpack_from('<2I', data, offset)
        require(size >= 8 and offset + size <= end, 'Invalid load command size')
        if command == 0x32:  # LC_BUILD_VERSION
            require(size >= 24, 'Truncated LC_BUILD_VERSION')
            platforms.append(struct.unpack_from('<I', data, offset + 8)[0])
        offset += size
    require(offset == end, 'Load command count/size mismatch')
    require(platforms == [2 if platform == 'iphoneos' else 7], 'Wrong Mach-O platform: ' + str(path))
    return data


def literal(source, pattern):
    match = re.search(pattern, source, re.S)
    require(match is not None, 'Native capability declaration changed; review parser')
    parts = re.findall(r'"[^"\\]*"', match.group(1))
    require(parts and re.sub(r'"[^"\\]*"|\s+', '', match.group(1)) == '', 'Nonliteral capability declaration')
    return ''.join(json.loads(part) for part in parts)


def preflight(snapshot, platform, build_receipt_path, bundle_identifier=BUNDLE_ID):
    require(bundle_identifier in BUNDLE_NAMES, 'Unsupported delivery bundle identifier')
    snapshot = snapshot.resolve()
    record = json.loads(build_receipt_path.read_text())
    require(type(record.get('schemaVersion')) is int and record['schemaVersion'] == 1 and record.get('status') == 'built', 'A successful ABI3 build receipt is required')
    require(record.get('inputsUnchanged') is True, 'Build inputs changed')
    require(Path(record['snapshot']).resolve() == snapshot, 'Wrong build snapshot')
    inputs = record['inputSHA256']
    verify_files(inputs)
    require(snapshot_files(snapshot) == inputs, 'Snapshot source manifest differs from the build')
    for key in ('rootCommit', 'mobileEngineCommit'):
        require(isinstance(record.get(key), str) and re.fullmatch(r'[0-9a-f]{40}|[0-9a-f]{64}', record[key]), 'Invalid build revision: ' + key)
    platform_record = record['platforms'][platform]
    app = Path(platform_record['app']).resolve()
    require(app == snapshot / ('HostProducts/' + APP_CONFIGURATION[platform] + '-' + platform) / (BUNDLE_NAMES[bundle_identifier] + '.app'), 'Wrong input app path')
    app_files = tree_files(app)
    require(app_files and app_files == platform_record['appFiles'], 'Input app differs from the compiled bundle')
    require('RPGMRRuntimeBuildIdentity.json' not in app_files, 'Input app already finalized')
    info = plistlib.loads((app / 'Info.plist').read_bytes())
    require(info.get('CFBundleIdentifier') == bundle_identifier, 'Compiled app bundle differs from requested delivery identity')
    expected_platform = 'iPhoneOS' if platform == 'iphoneos' else 'iPhoneSimulator'
    require(info.get('CFBundleSupportedPlatforms') == [expected_platform], 'Wrong app plist platform')
    require(isinstance(info.get('CFBundleShortVersionString'), str) and info['CFBundleShortVersionString'], 'Missing app version')
    require(isinstance(info.get('CFBundleVersion'), str) and info['CFBundleVersion'], 'Missing app build')
    macho_platform(checked_file(app, info['CFBundleExecutable']), platform)
    # Debug app builds use a small executable stub plus a .debug.dylib. Validate
    # every embedded Mach-O, not just the stub or the private MRI frameworks.
    for relative in app_files:
        candidate = app / relative
        with candidate.open('rb') as stream:
            magic = stream.read(4)
        if magic in (b'\xcf\xfa\xed\xfe', b'\xfe\xed\xfa\xcf',
                     b'\xca\xfe\xba\xbe', b'\xbe\xba\xfe\xca',
                     b'\xca\xfe\xba\xbf', b'\xbf\xba\xfe\xca',
                     b'\xce\xfa\xed\xfe', b'\xfe\xed\xfa\xce'):
            data = macho_platform(candidate, platform)
            if platform == 'iphoneos':
                for hook in TEST_HOOKS:
                    require(hook not in data, 'Test hook in a delivery: ' + hook.decode() + ' in ' + relative)
    for name in ('18', '19', '31'):
        require(not (app / ('Frameworks/RPGMRRuby' + name + '.framework')).exists(), 'Input app already contains MRI images')

    images = snapshot / ('DeviceSessionFrameworks' if platform == 'iphoneos' else 'SessionFrameworks')
    binding_receipt_path = images / 'receipt.json'
    require(Path(platform_record['bindingReceipt']).resolve() == binding_receipt_path, 'Wrong binding receipt path')
    require(sha(binding_receipt_path) == platform_record['bindingReceiptSHA256'], 'Binding receipt changed')
    binding = json.loads(binding_receipt_path.read_text())
    require(type(binding.get('schema')) is int and binding['schema'] == 1 and binding.get('status') == 'built' and type(binding.get('bindingABI')) is int and binding['bindingABI'] == 3, 'ABI3 bindings were not built successfully')
    require(binding.get('platform') == platform and binding.get('inputsUnchanged') is True, 'Binding platform or inputs mismatch')
    require(set(binding['results']) == set(VERSIONS), 'Missing or extra Ruby variants')
    verify_files(binding['inputSHA256'])
    require(binding['fingerprint'] == digest(binding['inputSHA256']), 'Binding fingerprint does not describe its input manifest')
    require((images / 'binding-fingerprint.txt').read_text().strip() == binding['fingerprint'], 'Fingerprint file changed')

    engine = snapshot / 'ThirdParty/mkxp-z-apple-mobile'
    source_paths = [engine / 'src/app_bridge.cpp', engine / 'binding/binding-mri.cpp',
                    snapshot / 'Sources/PlayerCore/CertifiedXPGameProfile.swift']
    for path in source_paths:
        require(str(path) in inputs, 'Capability source missing from build manifest: ' + str(path))
    host_literal = literal(source_paths[0].read_text(), r'const char \*mkxp_getHostCapabilities\(void\)\s*\{\s*return\s+((?:"[^"\\]*"\s*)+);\s*\}')
    binding_literal = literal(source_paths[1].read_text(), r'static const char rpgmrBindingCapabilities\[\]\s*=\s*((?:"[^"\\]*"\s*)+);')
    enum = re.search(r'public enum NativeEngineCapability[^\{]*\{(.*?)\n\}', source_paths[2].read_text(), re.S)
    require(enum is not None, 'Native capability enum changed')
    known = set(re.findall(r'case\s+\w+\s*=\s*"([a-z0-9_]+)"', enum.group(1)))
    require(bool(known), 'No known native capabilities')
    advertised = set(host_literal.split(';')) | set(binding_literal.split(';'))
    require(advertised - known == {EXPERIMENTAL_CAPABILITY}, 'Unexpected native capabilities or missing experimental marker')
    host_path = app / 'Frameworks/RPGMRNativeHost.framework/RPGMRNativeHost'
    host_hash = sha(host_path)
    require(host_hash == platform_record['hostSHA256'], 'Embedded host differs from build receipt')
    linked_host = snapshot / ('HostProducts/' + APP_CONFIGURATION[platform] + '-' + platform) / 'RPGMRNativeHost.framework/RPGMRNativeHost'
    require(binding['inputSHA256'].get(str(linked_host)) == host_hash, 'Bindings linked against a different host')
    host_data = macho_platform(host_path, platform)
    require(host_literal.encode() + b'\0' in host_data, 'Host capability bytes do not match its source')
    frameworks = {}
    evidence_hashes = {str(binding_receipt_path): sha(binding_receipt_path),
                       str(images / 'binding-fingerprint.txt'): sha(images / 'binding-fingerprint.txt')}
    gates = GATES
    for version in VERSIONS:
        result = binding['results'][version]
        name = 'RPGMRRuby' + version
        framework = images / (name + '.framework')
        require(set(tree_files(framework)) == {name, 'Info.plist'}, 'Unexpected MRI framework contents: ' + name)
        framework_info = plistlib.loads((framework / 'Info.plist').read_bytes())
        require(framework_info.get('CFBundleExecutable') == name and framework_info.get('CFBundleSupportedPlatforms') == [expected_platform], 'Wrong MRI plist variant/platform: ' + name)
        require(framework_info.get('CFBundleIdentifier') == 'com.alvarito.rpgmr.prototype.ruby' + version, 'Wrong MRI bundle identifier')
        require(sha(framework / name) == result['sha256'], 'MRI executable changed: ' + name)
        require(set(result['gates']) == gates, 'Missing or unknown private-runtime gates: ' + name)
        for gate in sorted(gates):
            gate_path = images / (version + '-' + gate + '-link.json')
            require(sha(gate_path) == result['gates'][gate], 'Gate receipt changed: ' + str(gate_path))
            evidence_hashes[str(gate_path)] = result['gates'][gate]
            evidence = json.loads(gate_path.read_text())
            require(evidence.get('pass') is True and evidence.get('sha256') == result['sha256'], 'Gate did not pass on this executable: ' + gate)
        flags = result['compileFlags']
        require(isinstance(flags, list) and all(isinstance(flag, str) for flag in flags), 'Invalid compiler argument list')
        require('-DRPGMR_NATIVE_ENGINE_COMMIT="' + record['mobileEngineCommit'] + '"' in flags, 'Engine revision does not match compiled binding')
        require('-DRPGMR_NATIVE_BINDING_SOURCE_FINGERPRINT="' + binding['fingerprint'] + '"' in flags, 'Compiled fingerprint mismatch')
        data = macho_platform(framework / name, platform)
        for value in (binding_literal, binding['fingerprint'], record['mobileEngineCommit']):
            require(value.encode() + b'\0' in data, 'Compiled metadata bytes missing: ' + name)
        frameworks[name + '.framework'] = tree_files(framework)
    source_fingerprint = digest(inputs)
    # This map matches the historical Swift field's explicit executable scope;
    # the separate receipt below also records every file in the complete bundle.
    executable_hashes = {p.name: sha(p / p.stem) for p in sorted((app / 'Frameworks').glob('*.framework')) if (p / p.stem).is_file()}
    executable_hashes.update({name: files[name[:-10]] for name, files in frameworks.items()})
    identity = {
        'schemaVersion': 2, 'appVersion': info['CFBundleShortVersionString'], 'buildNumber': info['CFBundleVersion'],
        'rootCommit': record['rootCommit'], 'rootSourceState': 'experimental-private-abi3-' + platform + '-unsigned-not-production',
        'rootSourceFingerprint': source_fingerprint, 'mobileEngineCommit': record['mobileEngineCommit'],
        'bindingSourceFingerprint': binding['fingerprint'], 'linkedNativeArtifactSetFingerprint': digest(executable_hashes),
        'nativeCapabilities': sorted(advertised & known),
    }
    return {'snapshot': snapshot, 'app': app, 'appFiles': app_files, 'images': images,
            'frameworks': frameworks, 'identity': identity, 'frameworkExecutableHashes': executable_hashes,
            'buildReceiptSHA256': sha(build_receipt_path), 'bindingReceiptSHA256': sha(binding_receipt_path),
            'inputSHA256': inputs, 'bindingInputSHA256': binding['inputSHA256'],
            'evidenceSHA256': evidence_hashes}


def finalize(snapshot, platform, build_receipt_path, output, bundle_identifier=BUNDLE_ID):
    output = output.absolute()
    require(not output.exists(), 'Output must be new; existing products are never replaced')
    require(snapshot.resolve() not in output.resolve().parents, 'Output must be outside the frozen snapshot')
    plan = preflight(snapshot, platform, build_receipt_path, bundle_identifier)
    output.parent.mkdir(parents=True, exist_ok=True)
    stage = Path(tempfile.mkdtemp(prefix='.' + output.name + '-staging-', dir=output.parent))
    try:
        app = stage / plan['app'].name
        shutil.copytree(plan['app'], app)
        require(tree_files(app) == plan['appFiles'], 'Input app changed while copying')
        for name, manifest in plan['frameworks'].items():
            destination = app / 'Frameworks' / name
            shutil.copytree(plan['images'] / name, destination)
            require(tree_files(destination) == manifest, 'MRI image changed while copying: ' + name)
        identity_path = app / 'RPGMRRuntimeBuildIdentity.json'
        identity_path.write_text(json.dumps(plan['identity'], indent=2) + '\n')
        verify_files(plan['inputSHA256'])
        verify_files(plan['bindingInputSHA256'])
        verify_files(plan['evidenceSHA256'])
        require(snapshot_files(plan['snapshot']) == plan['inputSHA256'], 'Source files added or removed while packaging')
        require(sha(build_receipt_path) == plan['buildReceiptSHA256'], 'Build receipt changed while packaging')
        require(tree_files(plan['app']) == plan['appFiles'], 'Original app changed while packaging')
        bundle_files = tree_files(app)
        receipt = {
            'schemaVersion': 1, 'status': 'packaged-unsigned', 'experimentalOnly': True,
            'bindingABI': 3, 'platform': platform, 'bundleIdentifier': bundle_identifier,
            'codeSigningPerformed': False, 'distributionSigningVerified': False,
            'linkerAdHocSignaturesMayBePresent': True,
            'installed': False, 'executed': False, 'gameplayVerified': False,
            'appRuntimeComplete': True, 'runtimeExecutionVerified': False,
            'app': str(output / app.name), 'sourceApp': str(plan['app']),
            'buildReceipt': str(build_receipt_path.resolve()), 'buildReceiptSHA256': plan['buildReceiptSHA256'],
            'bindingReceiptSHA256': plan['bindingReceiptSHA256'], 'finalizerSHA256': sha(Path(__file__)),
            'identity': plan['identity'], 'identitySHA256': sha(identity_path),
            'frameworkExecutableHashes': plan['frameworkExecutableHashes'], 'bundleFiles': bundle_files,
            'bundleFingerprint': digest(bundle_files), 'inputAppUnchanged': True,
            'experimentalCapabilitiesExcludedFromSwiftEnum': [EXPERIMENTAL_CAPABILITY],
            'limits': ['No distribution signing; linkers may emit ad hoc signatures without a resource seal',
                       'Static package, not an installable or execution-verified release',
                       'No VM, network, UIKit, game or device execution in this step',
                       'Native capabilities describe compiled declarations, not gameplay certification',
                       'rootSourceFingerprint is the build receipt full input map; artifact-set field covers framework executables'],
        }
        (stage / 'receipt.json').write_text(json.dumps(receipt, indent=2) + '\n')
        require(not output.exists(), 'Output appeared while staging; refusing replacement')
        publish_exclusive(stage, output)
        return receipt
    except BaseException as error:
        # Preserve diagnostic staging for inspection; never publish partial work
        # as a completed output and never overwrite the original app.
        (stage / 'failure.json').write_text(json.dumps({'status': 'failed', 'error': str(error), 'published': False}, indent=2) + '\n')
        raise


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--snapshot', type=Path, required=True)
    parser.add_argument('--platform', choices=['iphoneos', 'iphonesimulator'], required=True)
    parser.add_argument('--build-receipt', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--bundle-identifier', choices=tuple(BUNDLE_NAMES), default=BUNDLE_ID)
    args = parser.parse_args()
    try:
        receipt = finalize(args.snapshot, args.platform, args.build_receipt, args.output, args.bundle_identifier)
    except (OSError, ValueError, KeyError, TypeError) as error:
        parser.error(str(error))
    print(receipt['app'])


if __name__ == '__main__':
    main()
