#!/usr/bin/env python3
"""Sign a new local device delivery from a verified ABI3 package receipt.

Preserves the source package, requires an explicit provisioning profile and
entitlements, and never installs, launches or changes any device data.
"""
import argparse
import datetime
import fnmatch
import hashlib
import json
from pathlib import Path
import plistlib
import shutil
import subprocess


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def files(root):
    return {str(p.relative_to(root)): sha(p) for p in sorted(root.rglob('*')) if p.is_file()}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--package', type=Path, required=True)
    p.add_argument('--profile', type=Path, required=True)
    p.add_argument('--entitlements', type=Path, required=True)
    p.add_argument('--certificate', required=True)
    p.add_argument('--device', action='append', required=True)
    p.add_argument('--output', type=Path, required=True)
    a = p.parse_args()
    package = json.loads((a.package / 'receipt.json').read_text())
    assert package['status'] == 'packaged-unsigned' and package['bindingABI'] == 3
    assert package['platform'] == 'iphoneos'
    source = Path(package['app'])
    baseline = files(source)
    assert baseline == package['bundleFiles'], 'Package changed since verification'
    info = plistlib.loads((source / 'Info.plist').read_bytes())
    bundle = info['CFBundleIdentifier']
    assert bundle == package['bundleIdentifier']
    assert set(info['UIDeviceFamily']) == {1, 2}
    profile = plistlib.loads(subprocess.check_output(['security', 'cms', '-D', '-i', str(a.profile)]))
    assert profile['ExpirationDate'] > datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)
    assert set(a.device) <= set(profile['ProvisionedDevices'])
    assert a.certificate.lower() in {hashlib.sha1(c).hexdigest() for c in profile['DeveloperCertificates']}
    entitlements = plistlib.loads(a.entitlements.read_bytes())
    team = profile['TeamIdentifier'][0]
    assert entitlements['application-identifier'] == team + '.' + bundle
    assert entitlements['com.apple.developer.team-identifier'] == team
    allowed = profile['Entitlements']
    for name, value in entitlements.items():
        assert name in allowed, 'Missing entitlement: ' + name
        expected = allowed[name]
        if isinstance(value, list):
            assert all(any(fnmatch.fnmatchcase(v, pattern) for pattern in expected) for v in value), name
        elif isinstance(value, str):
            assert fnmatch.fnmatchcase(value, expected), name
        else:
            assert value == expected, name
    a.output.mkdir(parents=True, exist_ok=False)
    app = a.output / source.name
    shutil.copytree(source, app)
    shutil.copy2(a.profile, app / 'embedded.mobileprovision')
    record = {'status': 'signing', 'sourcePackage': str(a.package.resolve()),
              'sourceReceiptSHA256': sha(a.package / 'receipt.json'),
              'profileSHA256': sha(a.profile), 'profileUUID': profile['UUID'],
              'entitlements': entitlements, 'devices': a.device,
              'bundleIdentifier': bundle, 'build': info['CFBundleVersion'],
              'app': str(app.resolve()), 'commands': [], 'installed': False}
    def save():
        (a.output / 'receipt.json').write_text(json.dumps(record, indent=2) + '\n')
    def run(args):
        result = subprocess.run(args, capture_output=True, text=True)
        record['commands'].append({'argv': args, 'exit': result.returncode,
                                   'stdout': result.stdout, 'stderr': result.stderr})
        save()
        result.check_returncode()
        return result
    try:
        frameworks = sorted((app / 'Frameworks').glob('*.framework'))
        # GM8Runtime plays GameMaker 8 games natively.
        assert {x.stem for x in frameworks} == {'PlayerCore', 'IOSRuntimeKit', 'RPGMRNativeHost',
                                               'RPGMRRuby18', 'RPGMRRuby19', 'RPGMRRuby31',
                                               'GM8Runtime'}
        for item in frameworks + sorted(app.glob('*.dylib')):
            run(['codesign', '--force', '--sign', a.certificate, '--timestamp=none', str(item)])
        # Mach-O signing changes file bytes. Keep the runtime artifact-set
        # fingerprint truthful for the delivered frameworks, with the unsigned
        # package identity retained in its immutable source receipt.
        native = {p.name: sha(p / p.stem) for p in frameworks}
        identity_path = app / 'RPGMRRuntimeBuildIdentity.json'
        identity = json.loads(identity_path.read_text())
        identity['rootSourceState'] = 'local-private-abi3-iphoneos'
        identity['linkedNativeArtifactSetFingerprint'] = hashlib.sha256(
            json.dumps(native, sort_keys=True).encode()).hexdigest()
        assert identity['buildNumber'] == info['CFBundleVersion']
        identity_path.write_text(json.dumps(identity, indent=2) + '\n')
        run(['codesign', '--force', '--sign', a.certificate, '--timestamp=none',
             '--entitlements', str(a.entitlements), '--generate-entitlement-der', str(app)])
        run(['codesign', '--verify', '--deep', '--strict', str(app)])
        actual = run(['codesign', '-d', '--entitlements', ':-', str(app)])
        assert plistlib.loads(actual.stdout.encode()) == entitlements
        assert files(source) == baseline, 'Original package changed'
        record.update(status='signed-verified', sourceUnchanged=True, identity=identity,
                      signedFrameworkSHA256=native, bundleFiles=files(app))
        save()
        print(app)
    except BaseException as error:
        record.update(status='failed', error=repr(error))
        save()
        raise


if __name__ == '__main__':
    main()
