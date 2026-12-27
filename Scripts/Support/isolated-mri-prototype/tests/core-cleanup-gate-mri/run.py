#!/usr/bin/env python3
"""Directed, disposable core-cleanup receipt gates; explicit root authorization required."""
import argparse, hashlib, importlib.util, json, platform, re, shutil, subprocess
from pathlib import Path
HERE=Path(__file__).resolve().parent
PROTOTYPE=HERE.parent.parent
spec=importlib.util.spec_from_file_location('stdio_runner',HERE.parent/'stdio-mri/run.py')
common=importlib.util.module_from_spec(spec);spec.loader.exec_module(common)
sha,call=common.sha,common.call
SIMULATOR=common.SIMULATOR

def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--build-receipt',type=Path,required=True)
    ap.add_argument('--build-receipt-sha256',required=True)
    ap.add_argument('--broker-sha256',required=True)
    ap.add_argument('--output',type=Path,required=True)
    ap.add_argument('--execute-confirmed',action='store_true')
    a=ap.parse_args()
    if not a.execute_confirmed:ap.error('Await root-confirmed hashes and exclusive F4AA coordination; no execution authorized by preparation')
    bp=a.build_receipt.resolve()
    if sha(bp)!=a.build_receipt_sha256:ap.error('Root-confirmed build receipt mismatch')
    b=json.loads(bp.read_text())
    if b.get('status')!='built' or b.get('platform')!='iphonesimulator':ap.error('Accepted built simulator receipt required')
    for abi in ['standardStreamsABI','environmentIsolationABI','workerSignalMaskABI','privateSignalDomainABI','privateTimeLocaleABI']:
        if b.get(abi)!=1:ap.error('Required ABI absent '+abi)
    if a.output.exists():ap.error('Fresh output directory required')
    broker=PROTOTYPE/'app/session-signal-broker.c'
    if sha(broker)!=a.broker_sha256:ap.error('Permanent broker hash mismatch')
    sources=[Path(__file__).resolve(),HERE/'host.c',HERE/'fixture.rb',HERE/'README.md',
             HERE.parent/'mri-fixture-host.c',HERE.parent/'stdio-mri/run.py',broker,
             broker.with_suffix('.h'),bp,bp.parent/'inputs/session-signal-domain.h']
    for name,digest in b['inputSHA256'].items():
        p=bp.parent/'inputs'/name
        if sha(p)!=digest:ap.error('Core input pin mismatch '+name)
        sources.append(p)
    if 'rpgmr_session_cleanup_complete' not in (bp.parent/'inputs/session-zone.c').read_text():ap.error('Missing completion API')
    for version in ['18','19','31']:
        record=b['results'][version];p=Path(record['dylib'])
        if sha(p)!=record['dylibSHA256']:ap.error('Dylib hash mismatch '+version)
        sources.append(p)
        patch=(bp.parent/'inputs'/('ruby'+version+'.patch')).read_text()
        if 'rpgmr_session_cleanup_result' not in patch or 'if (rpgmr_session_signals_disarm()) return EXIT_FAILURE' not in patch:ap.error('Core gate missing '+version)
    before={str(p):sha(p) for p in sources}
    out=a.output.resolve();out.mkdir(parents=True);frozen=out/'frozen';frozen.mkdir()
    for p in [HERE/'host.c',HERE/'fixture.rb',HERE/'README.md',HERE.parent/'mri-fixture-host.c',broker,broker.with_suffix('.h'),bp.parent/'inputs/session-signal-domain.h']:
        shutil.copy2(p,frozen/p.name)
    shutil.copy2(bp,frozen/'core-build-receipt.json')
    (frozen/'source-pins.json').write_text(json.dumps(before,indent=2)+'\n')
    executable=out/'cleanup-gate-host'
    compile_result=None;calls=[];cases=[];booted=False;failure=None
    try:
        compile_result=call(['xcrun','--sdk','iphonesimulator','clang','-target',platform.machine()+'-apple-ios18.0-simulator',
          '-O0','-g','-Wall','-Wextra','-Wno-unused-function',frozen/'host.c',frozen/'session-signal-broker.c','-o',executable],out/'host-build',60)
        if compile_result['exit_code'] or compile_result['timeout']:raise RuntimeError('Fixture host compile failed; preserve first failure')
        devices=json.loads(subprocess.check_output(['xcrun','simctl','list','devices','-j']))
        device=next(d for group in devices['devices'].values() for d in group if d['udid']==SIMULATOR)
        if device['state']!='Shutdown':raise RuntimeError('Owned simulator must be Shutdown; refuse another active cohort')
        boot=call(['xcrun','simctl','boot',SIMULATOR],out/'simulator-boot');calls.append(boot);booted=boot['exit_code']==0
        if not booted:raise RuntimeError('Owned simulator boot failed')
        ready=call(['xcrun','simctl','bootstatus',SIMULATOR,'-b'],out/'simulator-ready',60);calls.append(ready)
        if ready['exit_code'] or ready['timeout']:raise RuntimeError('Simulator readiness failed')
        for version in ['18','19','31']:
            for scenario in ['at-exit-error','extra-lease']:
                work=out/('MRI'+version+'-'+scenario);work.mkdir()
                raw=call(['xcrun','simctl','spawn',SIMULATOR,executable,b['results'][version]['dylib'],work,scenario,frozen/'fixture.rb'],work/'process',60)
                text=Path(raw['stdout']).read_text(errors='replace')
                rows=re.findall(r'^CORE_CLEANUP scenario=(\S+) status=(-?\d+) errno=(\d+) complete=(\d+) pending=(\d+) leases=(\d+)$',text,re.M)
                common_pass=raw['exit_code']==0 and not raw['timeout'] and len(rows)==1 and rows[0][0]==scenario and rows[0][4]=='0' and 'CORE_CLEANUP_RESULT PASS processDiscarded=1 restoreGlobalCalls=0' in text and 'CLEANUP_FAILURE' not in text
                if scenario=='at-exit-error':
                    expected=bool(rows and int(rows[0][1])!=0 and rows[0][3:] == ('1','0','1') and 'CORE_COMPLETED PASS statusNonzero=1 complete=1 pending=0 disposeTLS=1 dlclose=1' in text and 'CORE_QUARANTINE' not in text)
                else:
                    # Capture and assert EBUSY using host C's
                    # errno constant, not a projected Python/macOS oracle.
                    expected=bool(rows and rows[0][1]=='1' and rows[0][3:] == ('0','0','2') and 'CORE_QUARANTINE PASS cleanupCalls=1 extraHostJoined=1 complete=0 disposeTLS=0 zoneFree=0 timeDestroy=0 stdioDestroy=0 dlclose=0 retry=0' in text and 'CORE_COMPLETED' not in text)
                passed=bool(common_pass and expected and (work/'at-exit-marker').read_bytes()==b'FINALIZER-RAN')
                cases.append({'version':version,'scenario':scenario,'pass':passed,'cleanupRows':rows,'call':raw,
                  'files':{p.name:{'size':p.stat().st_size,'sha256':sha(p)} for p in work.iterdir() if p.is_file()}})
                if not passed:raise RuntimeError('First cleanup gate failure '+version+' '+scenario)
    except Exception as e:failure=repr(e)
    finally:
        if booted:calls.append(call(['xcrun','simctl','shutdown',SIMULATOR],out/'simulator-shutdown',60))
    unchanged={p:{'before':digest,'after':sha(Path(p)),'unchanged':digest==sha(Path(p))} for p,digest in before.items()}
    passed=not failure and len(cases)==6 and all(c['pass'] for c in cases) and all(p['unchanged'] for p in unchanged.values()) and all(c['exit_code']==0 and not c['timeout'] for c in calls)
    receipt={'status':'pass' if passed else 'fail','failure':failure,'buildReceipt':str(bp),'buildReceiptSHA256':a.build_receipt_sha256,
      'simulator':SIMULATOR,'brokerSHA256':a.broker_sha256,'inputs':unchanged,'compilation':compile_result,'simulatorCalls':calls,'cases':cases,
      'limits':['Synthetic pure MRI only; no apps, games or devices','One disposable process per scenario; blocked VM never retried/freed/unloaded',
                'Completion API distinguishes native completion from Ruby exit status; it does not certify arbitrary VM reuse',
                'Host extra lease uses host code, host pthread_create and host pthread_join, not an image-created worker',
                'No restoration of global dispositions, ENV, TZ, locale or STDIO; positive restores owner-only mask/altstack after leave',
                'No internal destructor instrumentation; branch semantics pinned in the core patches, observable completion and explicit host-call controls']}
    (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n');print(out/'receipt.json')
    return 0 if passed else 1
if __name__=='__main__':raise SystemExit(main())
