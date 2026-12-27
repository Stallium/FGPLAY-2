#!/usr/bin/env python3
"""Prepare a new, separate audit app checkout for the isolated-session experiment.

This never modifies the shipping project, installs an app, or changes caches.
"""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[3]


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', required=True, type=Path)
    parser.add_argument('--bundle-identifier', choices=('com.alvarito.fgplay2.sessionaudit',
                        'com.alvarito.fgplay2.ios'), default='com.alvarito.fgplay2.sessionaudit')
    parser.add_argument('--build-number', type=int)
    parser.add_argument('--engine-artifacts', required=True, type=Path,
                        help='Existing directory containing Dependencies/ and ANGLE/')
    args = parser.parse_args()
    output, artifacts = args.output.resolve(), args.engine_artifacts.resolve()
    if output.exists() or REPO in output.parents or artifacts in output.parents:
        parser.error('Choose a new directory outside the repository and artifacts')
    if any(c.isspace() or c in '#$:' for c in str(output)):
        parser.error('Xcode/Make require an output path without whitespace, colon or expansion characters')
    for item in ['Dependencies/build-iphonesimulator-arm64/lib', 'ANGLE/iphonesimulator']:
        if not (artifacts / item).is_dir():
            parser.error('Missing simulator artifacts: ' + item)
    pins = json.loads((HERE / 'source-fingerprints.json').read_text())
    for name, values in pins.items():
        if sha(REPO / name) != values['before']:
            parser.error('Source changed since prototype review: ' + name)
    output.mkdir()
    for name in ['Sources', 'Tests', 'Resources', 'MacResources', 'IOSResources',
                 'ThirdParty', 'Scripts', 'Licenses', 'THIRD_PARTY_NOTICES.md', 'project.yml']:
        subprocess.run(['/bin/cp', '-cR', str(REPO / name), str(output / name)], check=True)
    (output / '.build').mkdir()
    (output / '.build/ios-engine').symlink_to(artifacts, target_is_directory=True)
    subprocess.run(['/usr/bin/patch', '--batch', '--fuzz=0', '-p1', '-i',
                    str(HERE / 'session-app.patch')], cwd=output, check=True)
    for name, values in pins.items():
        if sha(output / name) != values['after']:
            raise RuntimeError('Patched source does not match reviewed prototype: ' + name)
    prototype = output / 'Sources/IOSSessionPrototype'
    prototype.mkdir(exist_ok=True)
    for name in ['session-image.cpp', 'session-image.h', 'host-directory.h',
                 'session-runtime.cpp', 'session-runtime.h', 'session-streams.cpp',
                 'session-streams.h', 'session-signal-broker.c', 'session-signal-broker.h']:
        (prototype / name).write_bytes((HERE / name).read_bytes())
    for name in ['session-signal-domain.h', 'session-dynamic-loader.h']:
        (prototype / name).write_bytes((HERE.parent / name).read_bytes())

    config = json.loads(subprocess.check_output([
        'ruby', '-ryaml', '-rjson', '-e', 'puts JSON.generate(YAML.load_file(ARGV[0]))',
        str(output / 'project.yml')], text=True))
    app = config['targets']['RPGMakerRunnerIOS']
    acknowledgement = output / 'IOSResources/IsolatedRubyAcknowledgements.txt'
    acknowledgement.write_text(
        (HERE.parent / 'vendor/darwin-strftime/ACKNOWLEDGEMENT.txt').read_text()
        + '\nIANA tzcode 2026e:\n'
        + (HERE.parent / 'vendor/tzcode2026e/LICENSE').read_text())
    app['sources'].append({'path': 'IOSResources/IsolatedRubyAcknowledgements.txt',
                           'buildPhase': 'resources'})
    settings = app['settings']['base']
    # Audit remains the default. Updating the principal app is an explicit
    # delivery choice; keep its CloudKit/shared-keychain entitlements.
    principal = args.bundle_identifier == 'com.alvarito.fgplay2.ios'
    product_name = 'FGplay 2' if principal else 'RPGMR Session Audit'
    settings['PRODUCT_BUNDLE_IDENTIFIER'] = args.bundle_identifier
    settings['PRODUCT_NAME'] = product_name
    settings['INFOPLIST_KEY_CFBundleDisplayName'] = product_name
    settings['CODE_SIGN_ENTITLEMENTS'] = ('IOSResources/RPGMakerRunnerIOS.entitlements' if principal
                                         else 'IOSResources/SessionAudit.entitlements')
    if args.build_number is not None:
        if args.build_number <= 0:
            parser.error('Build number must be positive')
        settings['CURRENT_PROJECT_VERSION'] = str(args.build_number)
    import plistlib
    (output / 'IOSResources/SessionAudit.entitlements').write_bytes(plistlib.dumps({}))
    config['targets']['RPGMakerRunnerIOSUITests']['settings']['base']['PRODUCT_BUNDLE_IDENTIFIER'] = 'com.alvarito.fgplay2.sessionaudit.ui-tests'
    native = [x for x in app['sources'] if x == 'Sources/IOSMobileHost' or
              isinstance(x, dict) and x.get('path', '').startswith('ThirdParty/')]
    app['sources'] = [x for x in app['sources'] if x not in native]
    flags = [x for x in settings['OTHER_LDFLAGS'] if 'merged.o' not in x and x != '-lSDL2main']
    flags = ['-Wl,-force_load,$(DEPENDENCY_SEARCH_PATH)/lib/libSDL2.a' if x == '-lSDL2' else x for x in flags]
    flags += ['-framework IOSurface', '-framework OpenGLES']
    host = dict(settings)
    host.update({
        'PRODUCT_BUNDLE_IDENTIFIER': 'com.alvarito.fgplay2.sessionprototype.host',
        'PRODUCT_NAME': 'RPGMRNativeHost', 'GENERATE_INFOPLIST_FILE': 'YES',
        'INFOPLIST_FILE': '', 'CODE_SIGN_ENTITLEMENTS': '', 'OTHER_LDFLAGS': flags,
        'GCC_PREPROCESSOR_DEFINITIONS': settings['GCC_PREPROCESSOR_DEFINITIONS'] + ['RPGMR_DYNAMIC_SESSION'],
        'HEADER_SEARCH_PATHS': settings['HEADER_SEARCH_PATHS'] + ['$(SRCROOT)/Sources/IOSSessionPrototype'],
        'DEFINES_MODULE': 'NO', 'SWIFT_EMIT_LOC_STRINGS': 'NO',
        # The app keeps Debug diagnostics, but per-frame renderer/audio work
        # must use normal optimization on device and simulator. No fast-math,
        # quality reduction or frame skipping is introduced by this setting.
        'GCC_OPTIMIZATION_LEVEL': '2',
    })
    config['targets']['RPGMRNativeHost'] = {
        'type': 'framework', 'platform': 'iOS', 'deploymentTarget': '16.0',
        'sources': native + ['Sources/IOSSessionPrototype'], 'settings': {'base': host},
    }
    app['dependencies'].append({'target': 'RPGMRNativeHost', 'embed': True})
    settings['OTHER_LDFLAGS'] = ['$(inherited)', '-lSDL2main']
    app['preBuildScripts'] = [s for s in app['preBuildScripts'] if s['name'] == 'Assemble mkxp-z Assets.bundle']
    # Shipping attestations assume merged objects. A separate, explicitly
    # experimental identity must be generated after embedding these images.
    app['postBuildScripts'] = []
    (output / 'project.json').write_text(json.dumps(config, indent=2) + '\n')
    subprocess.run(['xcodegen', 'generate', '--spec', 'project.json'], cwd=output, check=True)
    receipt = {
        'experimentalOnly': True, 'built': False, 'installed': False,
        'source': str(REPO), 'output': str(output), 'artifacts': str(artifacts),
        'sourcePins': pins,
        'prototypeInputs': {p.name: sha(p) for p in HERE.iterdir() if p.is_file()},
    }
    (output / 'prototype-prepare-receipt.json').write_text(json.dumps(receipt, indent=2) + '\n')
    print(output)


if __name__ == '__main__':
    main()
