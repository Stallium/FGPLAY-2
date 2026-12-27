#!/usr/bin/env python3
"""Small pure MRI31 VM signal-policy cohort; normal or uncaughtTERM A/B."""
import argparse,difflib,importlib.util,json,platform,re,shutil,subprocess
from pathlib import Path
HERE=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location('domain_runner',HERE/'run.py');m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
sha,call=m.sha,m.call

def hostSource(base):
    host=m.transform(base)
    start=host.index('        if(!maskCheckpoint("after-Ruby-init"))failed=1;')
    end=host.index('        if(!maskCheckpoint("before-cleanup")',start)
    host=host[:start]+'''        if(!maskCheckpoint("after-Ruby-init"))failed=1;
        int loaded=0;api.eval(fixture,&loaded);REQUIRE(!loaded);
        char code[128];snprintf(code,sizeof code,"RPGMRPolicyFixture.%s",scenario);
        policyState=0;api.eval(code,&policyState);
        report_printf("POLICY_EVAL cycle=%d scenario=%s state=%d\\n",cycle,scenario,policyState);
        REQUIRE((!strcmp(scenario,"normal")&&!policyState)||(!strcmp(scenario,"term")&&policyState));
        REQUIRE(maskCheckpoint("after-policy"));
''' + host[end:]
    host=host.replace('char *workers=source(argv[4],0);REQUIRE(workers);','const char *scenario=argv[4];int expectedStatus=!strcmp(scenario,"term")?143:0;')
    host=host.replace('if(!maskCheckpoint("after-zone-dispose")||cleanupResult||!hostGate("after-zone-dispose"))failed=1;','if(!maskCheckpoint("after-zone-dispose")||cleanupResult!=expectedStatus||!hostGate("after-zone-dispose"))failed=1;')
    start=host.index('static int evalStep(');end=host.index('\n}\n',start)+3
    host=host[:start]+host[end:]
    # No unrelated repetition of the80 STDIO/worker suite in policy cohort.
    host=re.sub(r'    const char \*steps\[\]=\{.+?\};\n','',host)
    return host

def main():
    ap=argparse.ArgumentParser(description=__doc__);ap.add_argument('--build-receipt',type=Path,required=True);ap.add_argument('--broker-sha256',required=True);ap.add_argument('--source-cohort',type=Path,required=True,help='Frozen failing cohort replayed byte-for-byte except accepted broker C/header');ap.add_argument('--scenario',choices=['normal','term'],required=True);ap.add_argument('--output',type=Path,required=True);ap.add_argument('--execute-confirmed',action='store_true');a=ap.parse_args()
    if not a.execute_confirmed:ap.error('Coordinated authorization required')
    if a.output.exists():ap.error('New evidence folder required')
    bp=a.build_receipt.resolve();b=json.loads(bp.read_text());record=b['results']['31'];lib=Path(record['dylib']);prototype=HERE.parent.parent
    broker=prototype/'app/session-signal-broker.c';header=prototype/'app/session-signal-broker.h'
    if b.get('status')!='built' or b.get('platform')!='iphonesimulator' or any(b.get(k)!=1 for k in ['environmentIsolationABI','standardStreamsABI','workerSignalMaskABI','privateSignalDomainABI']):ap.error('Accepted private domain build required')
    if sha(broker)!=a.broker_sha256 or sha(lib)!=record['dylibSHA256']:ap.error('Identity mismatch')
    out=a.output.resolve();out.mkdir(parents=True);frozen=out/'frozen';frozen.mkdir()
    paths=[Path(__file__).resolve(),HERE/'signal-policy.rb',HERE/'domain-control.h',HERE/'host-mask.h',HERE/'run.py',HERE/'EXPECTATIONS.md',broker,header,HERE.parent/'mri-fixture-host.c',m.STDIO/'host.c',bp,bp.parent/'inputs/session-signal-domain.h']
    before={str(p):sha(p) for p in paths}
    for p in paths:shutil.copy2(p,frozen/('stdio-host.c' if p==m.STDIO/'host.c' else 'core-build-receipt.json' if p==bp else p.name))
    for name,digest in b['inputSHA256'].items():
        p=bp.parent/'inputs'/name
        if sha(p)!=digest:ap.error('Input pin mismatch')
        before[str(p)]=sha(p)
    before[str(lib)]=sha(lib)
    original=(m.STDIO/'host.c').read_text();generated=hostSource(original)
    (frozen/'generated-host.c').write_text(generated)
    (frozen/'host-transform.diff').write_text(''.join(difflib.unified_diff(original.splitlines(True),generated.splitlines(True),fromfile='stdio-host.c',tofile='policy-host.c')))
    # Harness-owned copy only: feed actual protected Ruby tag to cleanup and
    # accept143 in TERM case. Original domain-control/base suite untouched.
    control=(HERE/'domain-control.h').read_text()
    control='static int policyState;\n'+control.replace('api->cleanup(0)','api->cleanup(policyState)')
    (frozen/'domain-control.h').write_text(control)
    # Replay actual frozen runtime-bearing fixtures/header/generated host.
    # The sole runtime change is broker C/header. Corrected inspector stays
    # in this runner and cannot alter the source of the exercised child.
    previous=a.source_cohort.resolve();prior=json.loads((previous/'receipt.json').read_text())
    if prior['build_receipt_sha256']!=sha(bp) or prior['dylib_sha256']!=sha(lib):ap.error('Replay must use identical core build/library')
    replay_names=['generated-host.c','domain-control.h','host-mask.h','signal-policy.rb','mri-fixture-host.c','session-signal-domain.h']
    replay={}
    for name in replay_names:
        p=previous/'frozen'/name
        if sha(p)!=prior['frozen'][name]:ap.error('Prior frozen file identity mismatch')
        before[str(p)]=sha(p);shutil.copy2(p,frozen/name);replay[name]=sha(p)
    actual=(frozen/'generated-host.c').read_text()
    (frozen/'host-transform.diff').write_text(''.join(difflib.unified_diff(original.splitlines(True),actual.splitlines(True),fromfile='stdio-host.c',tofile='replayed-policy-host.c')))
    (out/'replay-chain.json').write_text(json.dumps({'previous_receipt':str(previous/'receipt.json'),'previous_receipt_sha256':sha(previous/'receipt.json'),'identical_replayed_inputs':replay,'changed_runtime_inputs':['session-signal-broker.c','session-signal-broker.h'],'inspector_change_only':'21 checkpoints corrected; actual frozen generated child source unchanged'},indent=2)+'\n')
    host=out/'policy-host'
    compilation=call(['xcrun','--sdk','iphonesimulator','clang','-target',platform.machine()+'-apple-ios18.0-simulator','-g','-O0','-Wall','-Wextra',frozen/'generated-host.c',frozen/'session-signal-broker.c','-o',host],out/'host-build')
    calls=[];booted=False;result=None;failure=None
    try:
        if compilation['exit_code'] or compilation['timeout']:raise RuntimeError('Test host compile failed')
        inventory=json.loads(subprocess.check_output(['xcrun','simctl','list','devices','-j']));d=next(d for g in inventory['devices'].values() for d in g if d['udid']==m.module.SIMULATOR)
        if d['state']!='Shutdown':raise RuntimeError('Assigned simulator not Shutdown')
        boot=call(['xcrun','simctl','boot',m.module.SIMULATOR],out/'simulator-boot');calls.append(boot);booted=boot['exit_code']==0
        if not booted:raise RuntimeError('Boot failed')
        ready=call(['xcrun','simctl','bootstatus',m.module.SIMULATOR,'-b'],out/'simulator-ready',60);calls.append(ready)
        if ready['exit_code'] or ready['timeout']:raise RuntimeError('Readiness failed')
        work=out/'MRI31';work.mkdir()
        result=call(['xcrun','simctl','spawn',m.module.SIMULATOR,host,lib,work,frozen/'signal-policy.rb',a.scenario],work/'process')
        text=Path(result['stdout']).read_text(errors='replace');status='143' if a.scenario=='term' else '0'
        result['checks']={s:re.findall(r'^POLICY_CHECK (\S+) (PASS|FAIL)$',(work/s/'policy-results').read_text(),re.M) for s in ['A','B'] if (work/s/'policy-results').exists()}
        result['evals']=re.findall(r'^POLICY_EVAL cycle=(\d) scenario=(\S+) state=(\d+)$',text,re.M)
        result['cleanup']=re.findall(r'^STDIO_CLEANUP cycle=(\d) result=(\d+) restoreHost=0$',text,re.M)
        result['quiescence']=re.findall(r'^DOMAIN_QUIESCENCE cycle=(\d) nativeThreadsClean=1 ownerOnlyLease=1 leases=1 cleanup=(\d+)$',text,re.M)
        result['finish']=re.findall(r'^DOMAIN_FINISH cycle=(\d) leave=0 finish=0 brokerFinish=0 leases=0 joinedWorkers=1 restoreGlobalCalls=0$',text,re.M)
        result['resources']=re.findall(r'^RESOURCE_GATE cycle=(\d) clean=(\d) .+$',text,re.M)
        result['unloads']=re.findall(r'^UNLOAD cycle=(\d) dlclose=0 noLoad=0 rubyImages=0$',text,re.M)
        result['kernel']=re.findall(r'^KERNEL_SLOT_GATE stage=(\S+) clean=(\d) changed=(\d+) slots=(\d+) brokerValid=(\d) restoreGlobalCalls=0$',text,re.M)
        result['mask']=re.findall(r'^HOST_MASK_RESULT (PASS|FAIL) mainDiffs=(\d+) peerDiffs=(\d+) workerResult=(\d+) restoredMain=0 restoredPeer=0$',text,re.M)
        result['host_stdio']=re.findall(r'^HOST_STDIO_GATE stage=(\S+) clean=(\d) .+$',text,re.M)
        result['owner_restore']=re.findall(r'^HOST_SIGNAL_CONTEXT_GATE stage=after-domain-owner-restore clean=(\d) .+$',text,re.M)
        count=19 if a.scenario=='normal' else 4
        checkpass=len(result['checks'])==2 and all(len(c)==count and all(v=='PASS' for _,v in c) for c in result['checks'].values())
        expectedFiles={'host-in':b'HOST_INPUT','host-out':b'HOST_OUT_BASE','host-err':b'HOST_ERR_BASE','host-open-during':b'HOST_LATER','host-open-live-image':b'LIVE'}
        result['host_files']={n:(work/n).read_bytes()==v for n,v in expectedFiles.items() if (work/n).exists()}
        result['private_stderr']={s:(work/s/'session-err').read_text(errors='replace') for s in ['A','B'] if (work/s/'session-err').exists()}
        result['term_markers']={s:(work/s/'term-marker').exists() and (work/s/'term-marker').read_bytes()==b'before-self-TERM' for s in ['A','B']}
        evalpass=len(result['evals'])==2 and [x[0] for x in result['evals']]==['0','1'] and all(x[1]==a.scenario and (x[2]!='0' if a.scenario=='term' else x[2]=='0') for x in result['evals'])
        result['pass']=bool(result['exit_code']==0 and not result['timeout'] and checkpass and evalpass and result['cleanup']==[('0',status),('1',status)] and result['quiescence']==[('0',status),('1',status)] and result['finish']==['0','1'] and result['resources']==[('0','1'),('1','1')] and result['unloads']==['0','1'] and len(result['kernel'])==21 and all(x[1]=='1' and x[2]=='0' and int(x[3])>=20 and x[4]=='1' for x in result['kernel']) and result['mask']==[('PASS','0','0','0')] and len(result['host_stdio'])>=10 and all(x[1]=='1' for x in result['host_stdio']) and result['owner_restore']==['1','1'] and len(result['host_files'])==5 and all(result['host_files'].values()) and (a.scenario!='term' or all(result['term_markers'].values())) and not re.search(r'HOST_SIGNALS_RESTORED|HOST_SIGNAL_MASK_FIXTURE_MUTATED|HOST_SCOPE_RESTORED',text))
        if not result['pass']:raise RuntimeError('Policy/resource/kernel/mask gate failed; stop and preserve')
    except Exception as e:failure=repr(e)
    finally:
        if booted:calls.append(call(['xcrun','simctl','shutdown',m.module.SIMULATOR],out/'simulator-shutdown'))
        inventory=json.loads(subprocess.check_output(['xcrun','simctl','list','devices','-j']));final=next(d for g in inventory['devices'].values() for d in g if d['udid']==m.module.SIMULATOR)
        (out/'simulator-final-state.json').write_text(json.dumps(final,indent=2)+'\n')
    unchanged={p:{'before':h,'after':sha(Path(p)),'unchanged':h==sha(Path(p))} for p,h in before.items()}
    passed=not failure and result and result['pass'] and all(x['unchanged'] for x in unchanged.values()) and all(c['exit_code']==0 and not c['timeout'] for c in calls)
    receipt={'status':'pass' if passed else 'fail','scenario':a.scenario,'failure':failure,'build_receipt':str(bp),'build_receipt_sha256':sha(bp),'dylib_sha256':sha(lib),'broker_sha256':a.broker_sha256,'inputs':unchanged,'frozen':{p.name:sha(p) for p in frozen.iterdir()},'compilation':compilation,'simulator_calls':calls,'result':result,'limits':['Pure MRI31 only','No global dispositions/MAIN/peer/ENV/STDIO restoration','Only owner altstack/mask restored after leave','Self-signals are VM policy, not host OS signal delivery','Term cleanup status143 is measured; executable exits0 only after asserting it','No apps/games/devices/performance/fullbinding claim']}
    (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n');print(out/'receipt.json');return 0 if passed else 1
if __name__=='__main__':raise SystemExit(main())
