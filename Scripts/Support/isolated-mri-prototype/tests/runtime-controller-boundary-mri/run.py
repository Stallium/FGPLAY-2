#!/usr/bin/env python3
"""Directed, disposable real C++ runtime-controller gates; explicit root authorization required."""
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
    ap.add_argument('--runtime-cpp-sha256',required=True)
    ap.add_argument('--runtime-header-sha256',required=True)
    ap.add_argument('--output',type=Path,required=True)
    ap.add_argument('--execute-confirmed',action='store_true')
    a=ap.parse_args()
    if not a.execute_confirmed:ap.error('Await root-confirmed hashes and exclusive F4AA coordination; no execution authorized by preparation')
    bp=a.build_receipt.resolve()
    if sha(bp)!=a.build_receipt_sha256:ap.error('Root-confirmed build receipt mismatch')
    b=json.loads(bp.read_text())
    if b.get('status')!='built' or b.get('platform')!='iphonesimulator':ap.error('Accepted built simulator receipt required')
    for abi in ['standardStreamsABI','environmentIsolationABI','workerSignalMaskABI','privateSignalDomainABI','privateTimeLocaleABI','privateDynamicLoaderABI']:
        if b.get(abi)!=1:ap.error('Required ABI absent '+abi)
    if a.output.exists():ap.error('Fresh output directory required')
    broker=PROTOTYPE/'app/session-signal-broker.c'
    if sha(broker)!=a.broker_sha256:ap.error('Permanent broker hash mismatch')
    sources=[Path(__file__).resolve(),HERE/'host.c',HERE/'shim.cpp',HERE/'shim.h',HERE/'harmless-fixture.c',HERE/'README.md',HERE/'fixture.rb',PROTOTYPE/'app/session-runtime.cpp',PROTOTYPE/'app/session-runtime.h',
             HERE.parent/'mri-fixture-host.c',HERE.parent/'stdio-mri/run.py',broker,
             broker.with_suffix('.h'),bp,bp.parent/'inputs/session-signal-domain.h',bp.parent/'inputs/session-dynamic-loader.h']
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
    expectedRuntime={'session-runtime.cpp':a.runtime_cpp_sha256,'session-runtime.h':a.runtime_header_sha256}
    for name,digest in expectedRuntime.items():
        if sha(PROTOTYPE/'app'/name)!=digest:ap.error('Controller pin mismatch '+name)
    before={str(p):sha(p) for p in sources}
    out=a.output.resolve();out.mkdir(parents=True);frozen=out/'frozen';frozen.mkdir()
    for p in [Path(__file__).resolve(),HERE/'host.c',HERE/'shim.cpp',HERE/'shim.h',HERE/'harmless-fixture.c',HERE/'README.md',HERE/'fixture.rb',PROTOTYPE/'app/session-runtime.cpp',PROTOTYPE/'app/session-runtime.h',HERE.parent/'mri-fixture-host.c',broker,broker.with_suffix('.h'),bp.parent/'inputs/session-signal-domain.h',bp.parent/'inputs/session-dynamic-loader.h']:
        shutil.copy2(p,frozen/p.name)
    shutil.copy2(bp,frozen/'core-build-receipt.json')
    (frozen/'source-pins.json').write_text(json.dumps(before,indent=2)+'\n')
    executable=out/'cleanup-gate-host'
    compile_result=None;calls=[];cases=[];oracle=None;booted=False;failure=None
    try:
        compilation=[]
        mac=call(['xcrun','--sdk','macosx','clang++','-std=c++17','-Wall','-Wextra','-Werror','-I',frozen,'-c',frozen/'session-runtime.cpp','-o',out/'runtime-macos.o'],out/'runtime-macos-build',60)
        compilation.append(mac)
        if mac['exit_code'] or mac['timeout']:raise RuntimeError('Real controller macOS Werror compile failed')
        target=platform.machine()+'-apple-ios18.0-simulator'
        for name,compiler,extra in [('session-signal-broker.c','clang',['-Drpgmr_signal_broker_begin=fixture_real_broker_begin']),('host.c','clang',['-Wno-unused-function']),('session-runtime.cpp','clang++',['-std=c++17']),('shim.cpp','clang++',['-std=c++17'])]:
            row=call(['xcrun','--sdk','iphonesimulator',compiler,'-target',target,'-O0','-g','-Wall','-Wextra','-Werror','-I',frozen,*extra,'-c',frozen/name,'-o',out/(name+'.o')],out/(name+'-build'),60)
            compilation.append(row)
            if row['exit_code'] or row['timeout']:raise RuntimeError('Test host/controller object compile failed '+name)
        link=call(['xcrun','--sdk','iphonesimulator','clang++','-target',target,*[out/(n+'.o') for n in ['session-signal-broker.c','host.c','session-runtime.cpp','shim.cpp']],'-o',executable],out/'host-link',60)
        compilation.append(link);compile_result=compilation
        if link['exit_code'] or link['timeout']:raise RuntimeError('Test host link failed')
        native=out/'harmless_fixture.bundle'
        nativeBuild=call(['xcrun','--sdk','iphonesimulator','clang','-target',target,'-Wall','-Wextra','-Werror','-dynamiclib',frozen/'harmless-fixture.c','-o',native],out/'native-fixture-build',60)
        compilation.append(nativeBuild)
        if nativeBuild['exit_code'] or nativeBuild['timeout']:raise RuntimeError('Harmless native fixture compile failed')
        shutil.copy2(native,out/'harmless_fixture.so')
        for artifact in [native,out/'harmless_fixture.so']:before[str(artifact)]=sha(artifact)

        devices=json.loads(subprocess.check_output(['xcrun','simctl','list','devices','-j']))
        device=next(d for group in devices['devices'].values() for d in group if d['udid']==SIMULATOR)
        if device['state']!='Shutdown':raise RuntimeError('Owned simulator must be Shutdown; refuse another active cohort')
        boot=call(['xcrun','simctl','boot',SIMULATOR],out/'simulator-boot');calls.append(boot);booted=boot['exit_code']==0
        if not booted:raise RuntimeError('Owned simulator boot failed')
        ready=call(['xcrun','simctl','bootstatus',SIMULATOR,'-b'],out/'simulator-ready',60);calls.append(ready)
        if ready['exit_code'] or ready['timeout']:raise RuntimeError('Simulator readiness failed')
        oracleWork=out/'native-fixture-oracle';oracleWork.mkdir()
        oracle=call(['xcrun','simctl','spawn',SIMULATOR,executable,b['results']['31']['dylib'],oracleWork,'fixture-oracle',frozen/'fixture.rb',native],oracleWork/'process',60)
        oracleText=Path(oracle['stdout']).read_text(errors='replace')
        if oracle['exit_code'] or oracle['timeout'] or 'NATIVE_FIXTURE_ORACLE PASS loaded=1 constructorRan=1' not in oracleText or (oracleWork/'native-constructor-marker').read_bytes()!=b'CONSTRUCTOR':raise RuntimeError('Native fixture loadability oracle failed')

        for version in ['18','19','31']:
            for scenario in (['normal','at-exit-error','extra-lease','time-invalid'] if version=='31' else ['normal','at-exit-error']):
                work=out/('MRI'+version+'-'+scenario);work.mkdir()
                raw=call(['xcrun','simctl','spawn',SIMULATOR,executable,b['results'][version]['dylib'],work,scenario,frozen/'fixture.rb',native],work/'process',60)
                text=Path(raw['stdout']).read_text(errors='replace')
                rows=re.findall(r'^CORE_CLEANUP scenario=(\S+) status=(-?\d+) errno=(\d+) complete=(\d+) pending=(\d+) leases=(\d+)$',text,re.M)
                common_pass=raw['exit_code']==0 and not raw['timeout'] and 'CORE_CLEANUP_RESULT PASS processDiscarded=1 restoreGlobalCalls=0' in text and 'CLEANUP_FAILURE' not in text
                if scenario=='time-invalid':
                    expected='RUNTIME_ROLLBACK PASS rubyInitialized=0 complete=0 pending=0 transferred=1 callerCloses=0 ownerRestored=1 dlclose=1' in text and not rows and not (work/'at-exit-marker').exists()
                elif scenario in ['normal','at-exit-error']:
                    expected=bool(len(rows)==1 and rows[0][0]==scenario and (int(rows[0][1])==0 if scenario=='normal' else int(rows[0][1])!=0) and rows[0][3:]==('1','0','1') and 'CORE_COMPLETED PASS statusAccepted=1 complete=1 transferred=1 callerCloses=0 pending=0 disposeTLS=1 dlclose=1' in text and 'CORE_QUARANTINE' not in text and (work/'at-exit-marker').read_bytes()==b'FINALIZER-RAN')
                else:
                    expected=bool(len(rows)==1 and rows[0][0]==scenario and rows[0][1]=='1' and rows[0][3:]==('0','0','2') and 'CORE_QUARANTINE PASS cleanupCalls=1 extraHostJoined=1 complete=0 disposeTLS=0 zoneFree=0 timeDestroy=0 stdioDestroy=0 dlclose=0 retry=0' in text and 'CORE_COMPLETED' not in text and (work/'at-exit-marker').read_bytes()==b'FINALIZER-RAN')
                dynamic_pass = not (work/'native-constructor-marker').exists()
                if scenario!='time-invalid':
                    dynamic_pass=bool(dynamic_pass and 'DYNAMIC_REQUIRE_GATE PASS state=2 realRubyRequire=1 nativeMapped=0 constructorRan=0' in text
                        and (work/'native-require-results').read_text().splitlines()==['DENIED|'+str(native),'DENIED|'+str(native.with_suffix('.so'))]
                        and (work/'builtin-require-results').read_text()==('zlib|stringio|strscan|no-openssl' if version=='31' else 'zlib|stringio|strscan')
                        and ('DYNAMIC_RETIRE_GATE PASS state=3 nativeMapped=0 constructorRan=0' in text if scenario!='extra-lease' else 'DYNAMIC_RETIRE_GATE' not in text))
                boundary_pass = (('RUNTIME_CLEANUP_BOUNDARY' not in text) if scenario=='time-invalid' else
                    ('RUNTIME_CLEANUP_BOUNDARY BLOCKED owner=1 lease=2 pending=0 complete=0 retireCalls=0 destructionCalls=0' in text if scenario=='extra-lease' else
                     'RUNTIME_CLEANUP_BOUNDARY PASS owner=1 lease=1 pending=0 complete=1 retireCallsBeforeGate=0' in text))
                passed=bool(common_pass and expected and dynamic_pass and boundary_pass)
                cases.append({'version':version,'scenario':scenario,'pass':passed,'cleanupRows':rows,'call':raw,
                  'files':{p.name:{'size':p.stat().st_size,'sha256':sha(p)} for p in work.iterdir() if p.is_file()}})
                if not passed:raise RuntimeError('First cleanup gate failure '+version+' '+scenario)
    except Exception as e:failure=repr(e)
    finally:
        if booted:calls.append(call(['xcrun','simctl','shutdown',SIMULATOR],out/'simulator-shutdown',60))
    unchanged={p:{'before':digest,'after':sha(Path(p)),'unchanged':digest==sha(Path(p))} for p,digest in before.items()}
    passed=not failure and len(cases)==8 and all(c['pass'] for c in cases) and all(p['unchanged'] for p in unchanged.values()) and all(c['exit_code']==0 and not c['timeout'] for c in calls)
    receipt={'status':'pass' if passed else 'fail','failure':failure,'buildReceipt':str(bp),'buildReceiptSHA256':a.build_receipt_sha256,
      'simulator':SIMULATOR,'brokerSHA256':a.broker_sha256,'runtimeExpectedSHA256':expectedRuntime,'inputs':unchanged,'compilation':compile_result,'nativeFixtureOracle':oracle,'simulatorCalls':calls,'cases':cases,
      'limits':['Synthetic pure MRI only; no apps, games or devices','One disposable process per scenario; blocked VM never retried/freed/unloaded',
                'Completion API distinguishes native completion from Ruby exit status; it does not certify arbitrary VM reuse',
                'Host extra lease uses host code, host pthread_create and host pthread_join, not an image-created worker',
                'No restoration of global dispositions, ENV, TZ, locale or STDIO; positive restores owner-only mask/altstack after leave',
                'Real C++ controller owns begin/verifyCleanupBoundary/retire/rollback; shim only C ABI forwarding plus real broker token capture',
                'Normal/at_exit verify before retire; extra-lease fails verification and calls no retire/destruction; invalid-locale rollback calls no verify',
                'No real shState destruction in pure MRI fixture: proves the pre-destruction gate call and branch ordering only',
                'Native fixture constructor oracle is a separate non-MRI process; Ruby require must deny both existing aliases with the policy LoadError',
                'No internal destructor instrumentation; branch semantics pinned in core patches and controller; observable gates/disposal and unload controls']}
    (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n');print(out/'receipt.json')
    return 0 if passed else 1
if __name__=='__main__':raise SystemExit(main())
