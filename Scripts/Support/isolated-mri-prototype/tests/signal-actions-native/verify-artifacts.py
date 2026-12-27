#!/usr/bin/env python3
"""Optimized real objects, Darwin reset oracle and independent libc TSan control."""
import argparse, hashlib, json, shutil, subprocess
from pathlib import Path
HERE = Path(__file__).resolve().parent
def sha(p): return hashlib.sha256(p.read_bytes()).hexdigest()
def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--output', type=Path, required=True)
    args = ap.parse_args(); out = args.output.resolve()
    if out.exists(): ap.error('Output must be new')
    out.mkdir(parents=True); frozen = out/'frozen'; inputs = {}; records = []
    for source, rel in [(HERE.parent.parent/'session-signal-actions.c','session-signal-actions.c'),(HERE.parent.parent/'session-signal-actions.h','session-signal-actions.h'),(HERE/'oracle.c','tests/signal-actions-native/oracle.c'),(HERE/'tsan-kernel-control.c','tests/signal-actions-native/tsan-kernel-control.c'),(Path(__file__),'tests/signal-actions-native/verify-artifacts.py')]:
        source = source.resolve(); dest = frozen/rel; dest.parent.mkdir(parents=True, exist_ok=True); shutil.copy2(source,dest)
        inputs[str(source)] = {'beforeSHA256':sha(source), 'frozen':str(dest), 'frozenSHA256':sha(dest)}
        assert sha(source) == sha(dest); dest.chmod(dest.stat().st_mode & ~0o222)
    def call(argv, name):
        p = subprocess.run(list(map(str,argv)),capture_output=True,timeout=15,env={'PATH':'/usr/bin:/bin:/usr/sbin:/sbin'})
        (out/(name+'.stdout.txt')).write_bytes(p.stdout); (out/(name+'.stderr.txt')).write_bytes(p.stderr)
        return {'command':list(map(str,argv)), 'exitCode':p.returncode, 'stdout':str(out/(name+'.stdout.txt')), 'stderr':str(out/(name+'.stderr.txt'))}
    for sdk, target in [('macosx','arm64-apple-macosx14.0'),('iphoneos','arm64-apple-ios18.0'),('iphonesimulator','arm64-apple-ios18.0-simulator')]:
        sdkpath = subprocess.check_output(['xcrun','--sdk',sdk,'--show-sdk-path'],text=True).strip(); obj = out/(sdk+'.o')
        r = call(['xcrun','--sdk',sdk,'clang','-std=gnu11','-target',target,'-isysroot',sdkpath,'-O2','-Wall','-Wextra','-Werror','-c',frozen/'session-signal-actions.c','-o',obj],'build-'+sdk)
        r.update(kind='optimized-object',sdk=sdk,target=target)
        if r['exitCode'] == 0:
            nm = call(['xcrun','nm','-u',obj],'imports-'+sdk); imports = Path(nm['stdout']).read_text().split(); r.update(imports=imports,objectSHA256=sha(obj),pass_=nm['exitCode']==0 and imports==['___error'])
        else: r['pass_'] = False
        records.append(r)
    for name, src, flags in [('reset-oracle','oracle.c',[]),('libc-control-plain','tsan-kernel-control.c',[]),('libc-control-tsan','tsan-kernel-control.c',['-fsanitize=thread'])]:
        binary = out/name
        b = call(['xcrun','clang','-std=gnu11','-O1','-g','-Wall','-Wextra','-Werror']+flags+[frozen/'tests/signal-actions-native'/src,'-o',binary],'build-'+name)
        r = {'kind':name,'build':b}
        if b['exitCode'] == 0:
            r.update(run=call([binary],name),binarySHA256=sha(binary))
            text = Path(r['run']['stdout']).read_text(); r['pass_'] = r['run']['exitCode']==0 and ('match=1' in text if name=='reset-oracle' else 'hits=1 same=1' in text)
        else: r['pass_'] = False
        records.append(r)
    for p,r in inputs.items():
        r.update(afterSHA256=sha(Path(p)),frozenAfterSHA256=sha(Path(r['frozen'])));r['unchanged']=r['beforeSHA256']==r['afterSHA256'] and r['frozenSHA256']==r['frozenAfterSHA256']
    required = [r for r in records if r['kind']!='libc-control-tsan']
    good = all(r['pass_'] for r in required) and all(r['unchanged'] for r in inputs.values())
    receipt = {'status':'pass' if good else 'fail','scope':'Only object compilation and independent macOS children; iOS objects not linked/executed','inputs':inputs,'records':records,'controlPolicy':'libc-control-tsan is an observation, not a requirement for the private table. Its nonpass is preserved verbatim; no sanitizer handler or interposition is disabled.'}
    (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n'); print(json.dumps([(r['kind'],r.get('sdk'),r['pass_']) for r in records])); return 0 if good else 1
if __name__=='__main__': raise SystemExit(main())
