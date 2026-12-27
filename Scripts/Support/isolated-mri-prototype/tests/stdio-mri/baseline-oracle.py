#!/usr/bin/env python3
"""Expected-negative old MRI19 w+ oracle, never STDIO isolation acceptance."""
import argparse,json,platform,shutil,subprocess
from pathlib import Path
from run import call,sha,SIMULATOR,HERE

def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--build-receipt',required=True,type=Path);ap.add_argument('--output',required=True,type=Path)
    args=ap.parse_args();out=args.output.resolve();buildpath=args.build_receipt.resolve();build=json.loads(buildpath.read_text())
    if out.exists():ap.error('Output must be new')
    if build.get('status')!='built' or build.get('platform')!='iphonesimulator' or build.get('standardStreamsABI'):
        ap.error('Old simulator baseline without private STDIO required')
    record=build['results']['19'];lib=Path(record['dylib'])
    if sha(lib)!=record['dylibSHA256']:ap.error('Library pin mismatch')
    out.mkdir(parents=True);frozen=out/'frozen';frozen.mkdir();work=out/'work';work.mkdir()
    sources=[HERE/'baseline-oracle.c',HERE/'baseline-oracle.py',HERE/'run.py',HERE.parent/'mri-fixture-host.c',buildpath,lib]
    before={str(p):sha(p) for p in sources}
    for p in sources[:-1]:shutil.copy2(p,frozen/('core-build-receipt.json' if p==buildpath else p.name))
    host=out/'oracle';compilation=call(['xcrun','--sdk','iphonesimulator','clang','-target',platform.machine()+'-apple-ios18.0-simulator','-g','-O0',frozen/'baseline-oracle.c','-o',host],out/'build')
    calls=[];booted=False;failure=None;result=None;initial=None
    try:
        if compilation['exit_code'] or compilation['timeout']:raise RuntimeError('Host compile failed')
        inventory=json.loads(subprocess.check_output(['xcrun','simctl','list','devices','-j']))
        initial=next(d['state'] for group in inventory['devices'].values() for d in group if d['udid']==SIMULATOR)
        if initial!='Shutdown':raise RuntimeError('Do not take over simulator')
        boot=call(['xcrun','simctl','boot',SIMULATOR],out/'boot');calls.append(boot);booted=boot['exit_code']==0
        if not booted:raise RuntimeError('Boot failed')
        ready=call(['xcrun','simctl','bootstatus',SIMULATOR,'-b'],out/'ready',timeout=60);calls.append(ready)
        if ready['exit_code'] or ready['timeout']:raise RuntimeError('Readiness failed')
        result=call(['xcrun','simctl','spawn',SIMULATOR,host,lib,work],out/'process')
        text=Path(result['stdout']).read_text(errors='replace');err=(work/'oracle-host-err').read_text(errors='replace')
        result['private_error_log']=err
        result['expected_negative']=result['exit_code']==0 and not result['timeout'] and 'BASELINE_REOPEN_STATE=6' in text and 'BASELINE_EXCEPTION Errno::ENOENT:' in err and not (work/'newpath').exists()
        if not result['expected_negative']:raise RuntimeError('Expected legacy failure not reproduced')
    except Exception as e:failure=repr(e)
    finally:
        if booted:calls.append(call(['xcrun','simctl','shutdown',SIMULATOR],out/'shutdown'))
    inputs={p:{'before':v,'after':sha(Path(p)),'unchanged':v==sha(Path(p))} for p,v in before.items()}
    passed=not failure and result and result['expected_negative'] and all(c['exit_code']==0 and not c['timeout'] for c in calls) and all(v['unchanged'] for v in inputs.values())
    receipt={'status':'expected-negative-confirmed' if passed else 'fail','scope':'Old MRI19 semantic oracle only, no STDIO isolation/unload acceptance','failure':failure,'build_receipt':str(buildpath),'library_sha256':sha(lib),'inputs':inputs,'frozen':{p.name:sha(p) for p in frozen.iterdir()},'compilation':compilation,'simulator':SIMULATOR,'simulator_initial_state':initial,'simulator_calls':calls,'result':result,'files':{p.name:sha(p) for p in work.iterdir() if p.is_file()}}
    (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n');print(receipt['status'],out/'receipt.json');return 0 if passed else 1
if __name__=='__main__':raise SystemExit(main())
