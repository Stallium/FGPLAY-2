#!/usr/bin/env python3
"""Prepared real private domain MRI31 A/B; no global signal restoration."""
import argparse, difflib, importlib.util, json, platform, re, shutil, subprocess
from pathlib import Path
HERE=Path(__file__).resolve().parent
STDIO=HERE.parent/'stdio-mri'
spec=importlib.util.spec_from_file_location('stdio_runner',STDIO/'run.py')
module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module)
sha,call=module.sha,module.call

def transform(base):
    changes=[
      ('int main(int argc,char **argv) {','#include "domain-control.h"\n#include "host-mask.h"\nstatic int runMRI(int argc,char **argv) {'),
      ('reporter=dup(1);REQUIRE(reporter>=3);REQUIRE(argc==4);','REQUIRE(reporter>=3);REQUIRE(argc==5);'),
      ('char *fixture=source(argv[3],0);REQUIRE(fixture);','char *fixture=source(argv[3],0);REQUIRE(fixture);\n    char *workers=source(argv[4],0);REQUIRE(workers);'),
      ('return !state&&hostGate(stage);','return !state&&hostGate(stage)&&maskCheckpoint(stage);'),
      ('static int evalStep(API *api,const char *code,const char *stage) {','static int maskCheckpoint(const char *stage);\nstatic int evalStep(API *api,const char *code,const char *stage) {'),
      ('if(!failed&&!evalStep(&api,fixture,"fixture-loaded"))failed=1;',
       'if(!maskCheckpoint("after-Ruby-init"))failed=1;\n        if(!failed&&!evalStep(&api,fixture,"fixture-loaded"))failed=1;\n        if(!failed&&!evalStep(&api,workers,"workers-loaded"))failed=1;\n        if(!failed&&!evalStep(&api,"RPGMRWorkersFixture.run; RPGMRWorkersFixture.live","workers-run"))failed=1;'),
      ('if(!hostGate("before-cleanup"))failed=1;','if(!maskCheckpoint("before-cleanup")||!hostGate("before-cleanup"))failed=1;'),
      ('if(cleanupResult||!hostGate("after-zone-dispose"))failed=1;','if(!maskCheckpoint("after-zone-dispose")||cleanupResult||!hostGate("after-zone-dispose"))failed=1;'),
      ('if(destroyed||!hostGate("after-stdio-destroy"))failed=1;','if(!maskCheckpoint("after-stdio-destroy")||destroyed||!hostGate("after-stdio-destroy"))failed=1;'),
      ('if(!hostGate("after-unload"))failed=1;','if(!maskCheckpoint("after-unload")||!hostGate("after-unload"))failed=1;'),
      ('API api;REQUIRE(bindAPI(image,&api));','API api;REQUIRE(bindAPI(image,&api));REQUIRE(beginDomain(image,cycle));'),
      ('int cleanupResult=cleanupSession(&api,&scope,0,0);','int cleanupResult=domainCleanup(&api,&scope,cycle);'),
      ('_exit(failed?1:0);','return failed?1:0;'),
    ]
    for old,new in changes:
        if base.count(old)!=1:raise ValueError('Extraction anchor not unique '+old)
        base=base.replace(old,new)
    return base

def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--build-receipt',type=Path,required=True);ap.add_argument('--output',type=Path,required=True)
    ap.add_argument('--broker-sha256',required=True,help='Root-confirmed accepted permanent broker identity');ap.add_argument('--execute-confirmed',action='store_true');ap.add_argument('--expect',choices=['clean'],default='clean')
    a=ap.parse_args()
    if not a.execute_confirmed:ap.error('Build/simulator coordination required')
    if a.output.exists():ap.error('New evidence directory required')
    bp=a.build_receipt.resolve();b=json.loads(bp.read_text());record=b['results']['31']
    if b.get('status')!='built' or b.get('platform')!='iphonesimulator' or b.get('standardStreamsABI')!=1 or b.get('environmentIsolationABI')!=1:ap.error('Built ENV1 STDIO1 required')
    if b.get('workerSignalMaskABI')!=1 or b.get('privateSignalDomainABI')!=1:ap.error('Worker masks + private signal domain ABI1 required')
    if 'v26' in str(bp):ap.error('Superseded v26 never accepted')
    prototype=HERE.parent.parent
    broker=prototype/'app/session-signal-broker.c';broker_header=prototype/'app/session-signal-broker.h'
    if sha(broker)!=a.broker_sha256:ap.error('Accepted broker identity mismatch')
    if 'rpgmr_session_signals_disarm' not in (bp.parent/'inputs/ruby31.patch').read_text():ap.error('Required core disarm missing')
    if 'SIGPIPE' not in broker.read_text() or 'SIGFPE' not in broker.read_text() or 'SIGSYS' not in broker.read_text():ap.error('Accepted expanded reservations required')
    out=a.output.resolve();out.mkdir(parents=True);frozen=out/'frozen';frozen.mkdir()
    sources=[HERE/'run.py',HERE/'fixture.rb',HERE/'host-mask.h',HERE/'domain-control.h',HERE/'EXPECTATIONS.md',broker,broker_header,bp.parent/'inputs/session-signal-domain.h',STDIO/'host.c',STDIO/'fixture.rb',STDIO/'run.py',HERE.parent/'mri-fixture-host.c',bp]
    before={str(p):sha(p) for p in sources}
    for p in sources:
        name='stdio-'+p.name if p.parent==STDIO else ('core-build-receipt.json' if p==bp else p.name)
        shutil.copy2(p,frozen/name)
    for name,digest in b['inputSHA256'].items():
        p=bp.parent/'inputs'/name
        if sha(p)!=digest:ap.error('Input pin mismatch '+name)
        before[str(p)]=sha(p)
    lib=Path(record['dylib'])
    if sha(lib)!=record['dylibSHA256']:ap.error('Library pin mismatch')
    before[str(lib)]=sha(lib)
    # Preserve link proof but do not print its very large raw nm/import payload.
    for suffix in ['stdio','signal-mask','signal-domain']:
        p=bp.parent/('ruby31-'+suffix+'-link.json')
        if p.exists():
            v=json.loads(p.read_text())
            if not v.get('pass') or v['sha256']!=record['dylibSHA256']:ap.error('Link identity mismatch')
            before[str(p)]=sha(p);shutil.copy2(p,frozen/p.name)
    original=(STDIO/'host.c').read_text();generated=transform(original)
    (frozen/'generated-host.c').write_text(generated)
    (frozen/'host-transform.diff').write_text(''.join(difflib.unified_diff(original.splitlines(True),generated.splitlines(True),fromfile='stdio-mri/host.c',tofile='generated-host.c')))
    host=out/'worker-mask-host'
    compilation=call(['xcrun','--sdk','iphonesimulator','clang','-target',platform.machine()+'-apple-ios18.0-simulator','-O0','-g','-Wall','-Wextra',frozen/'generated-host.c',frozen/'session-signal-broker.c','-o',host],out/'host-build')
    calls=[];booted=False;result=None;failure=None
    try:
        if compilation['exit_code'] or compilation['timeout']:raise RuntimeError('Test host failed compilation')
        inventory=json.loads(subprocess.check_output(['xcrun','simctl','list','devices','-j']))
        device=next(d for g in inventory['devices'].values() for d in g if d['udid']==module.SIMULATOR)
        if device['state']!='Shutdown':raise RuntimeError('Owned simulator not Shutdown')
        boot=call(['xcrun','simctl','boot',module.SIMULATOR],out/'simulator-boot');calls.append(boot);booted=boot['exit_code']==0
        if not booted:raise RuntimeError('Boot failed')
        ready=call(['xcrun','simctl','bootstatus',module.SIMULATOR,'-b'],out/'simulator-ready',60);calls.append(ready)
        if ready['exit_code'] or ready['timeout']:raise RuntimeError('Readiness failed')
        work=out/'MRI31';work.mkdir()
        raw=call(['xcrun','simctl','spawn',module.SIMULATOR,host,lib,work,frozen/'stdio-fixture.rb',frozen/'fixture.rb'],work/'process')
        text=Path(raw['stdout']).read_text(errors='replace')
        filtered=re.sub(r'^STDIO_EVAL stage=workers-(?:loaded|run) state=\d+\n','',text,flags=re.M)
        path=work/'stdio-only-inspection.txt';path.write_text(filtered)
        scoped=dict(raw);scoped['stdout']=str(path)
        signal_context=re.findall(r'^HOST_SIGNAL_CONTEXT_GATE stage=after-domain-owner-restore clean=(\d) .+$',text,re.M)
        result=raw;stdio=module.inspect(scoped,work)
        # Explicit replacement of the legacy inspector's4 restoration gates:
        # this harness has2 owner-only context gates and no global restore.
        # No fabricated rows or projected signal observations are generated.
        stdio['legacy_inspector_pass']=stdio['pass']
        expected={'fixture-loaded','fresh','input','output','dup','fcntl','reopen-path','reopen-existing','reopen-io','gc','close'}
        stdio['pass']=bool(raw['exit_code']==0 and not raw['timeout'] and re.search(r'^STDIO_RESULT PASS .*restoreStdioCalls=0 restoreEnvironmentCalls=0$',text,re.M) and stdio['unloads']==['0','1'] and stdio['initializations']==['0','1'] and stdio['destroys']==['0','1'] and stdio['cleanup']==['0','1'] and stdio['environment_initializations']==2 and len(stdio['resources'])==2 and all(v=='1' for _,v in stdio['resources']) and signal_context==['1','1'] and len(stdio['host_gates'])>=20 and all(v=='1' for _,v in stdio['host_gates']) and len(stdio['evals'])==22 and {stage for stage,_ in stdio['evals']}==expected and all(v=='0' for _,v in stdio['evals']) and all(x['pass'] for x in stdio['ruby_sessions']) and all(stdio['host_file_matches'].values()))
        result['stdio_regression']=stdio
        result['worker_checks']={s:re.findall(r'^WORKER_CHECK (\S+) (PASS|FAIL)$',(work/s/'worker-results').read_text(),re.M) for s in ['A','B'] if (work/s/'worker-results').exists()}
        result['worker_evals']=re.findall(r'^STDIO_EVAL stage=(workers-\S+) state=(\d+)$',text,re.M)
        result['mask_checkpoints']=re.findall(r'^HOST_MASK_GATE stage=(\S+) mainClean=(\d) peerClean=(\d) mainDiffs=(\d+) peerDiffs=(\d+) mainChecks=(\d+) peerChecks=(\d+) restoredMain=0 restoredPeer=0$',text,re.M)
        result['mask_final']=re.findall(r'^HOST_MASK_RESULT (PASS|FAIL) mainDiffs=(\d+) peerDiffs=(\d+) workerResult=(\d+) restoredMain=0 restoredPeer=0$',text,re.M)
        result['owner_context']=signal_context
        result['kernel_slots']=re.findall(r'^KERNEL_SLOT_GATE stage=(\S+) clean=(\d) changed=(\d+) slots=(\d+) brokerValid=(\d) restoreGlobalCalls=0$',text,re.M)
        result['domain_begin']=re.findall(r'^DOMAIN_BEGIN cycle=(\d) token=(\d+) initialize=0 enter=0 beforeRubyInit=1 ownerCurrent=1 leases=1$',text,re.M)
        result['domain_quiescence']=re.findall(r'^DOMAIN_QUIESCENCE cycle=(\d) nativeThreadsClean=1 ownerOnlyLease=1 leases=1 cleanup=0$',text,re.M)
        result['domain_dispose']=re.findall(r'^DOMAIN_DISPOSE cycle=(\d) afterCleanupAndJoins=1 beforeLeave=1$',text,re.M)
        result['domain_finish']=re.findall(r'^DOMAIN_FINISH cycle=(\d) leave=0 finish=0 brokerFinish=0 leases=0 joinedWorkers=1 restoreGlobalCalls=0$',text,re.M)
        result['forbidden_restorations_absent']=not re.search(r'HOST_SIGNALS_RESTORED|HOST_SIGNAL_MASK_FIXTURE_MUTATED|HOST_SCOPE_RESTORED',text)
        domainpass=signal_context==['1','1'] and result['domain_begin'] and [x[0] for x in result['domain_begin']]==['0','1'] and len({x[1] for x in result['domain_begin']})==2 and result['domain_quiescence']==['0','1'] and result['domain_dispose']==['0','1'] and result['domain_finish']==['0','1'] and len(result['kernel_slots'])==45 and all(x[1]=='1' and x[2]=='0' and int(x[3])>=20 and x[4]=='1' for x in result['kernel_slots']) and result['forbidden_restorations_absent']
        workerpass=len(result['worker_checks'])==2 and all(len(c)==10 and all(v=='PASS' for _,v in c) for c in result['worker_checks'].values())
        expectclean=a.expect=='clean'
        maskpass=len(result['mask_final'])==1 and ((result['mask_final'][0]==('PASS','0','0','0') and raw['exit_code']==0 and len(result['mask_checkpoints'])==36 and all(x[1:3]==('1','1') for x in result['mask_checkpoints'])) if expectclean else (result['mask_final'][0][0]=='FAIL' and raw['exit_code']==9 and result['mask_final'][0][3]=='0'))
        result['pass']=bool(not raw['timeout'] and result['stdio_regression']['pass'] and workerpass and domainpass and maskpass and len(result['worker_evals'])==4 and all(v=='0' for _,v in result['worker_evals']))
        if not result['pass']:raise RuntimeError('Behavior/resource/mask gate failed; preserve and report')
    except Exception as e:failure=repr(e)
    finally:
        if booted:calls.append(call(['xcrun','simctl','shutdown',module.SIMULATOR],out/'simulator-shutdown'))
        inventory=json.loads(subprocess.check_output(['xcrun','simctl','list','devices','-j']))
        final=next(d for g in inventory['devices'].values() for d in g if d['udid']==module.SIMULATOR)
        (out/'simulator-final-state.json').write_text(json.dumps(final,indent=2)+'\n')
    unchanged={p:{'before':h,'after':sha(Path(p)),'unchanged':h==sha(Path(p))} for p,h in before.items()}
    passed=not failure and result and result['pass'] and all(x['unchanged'] for x in unchanged.values()) and all(c['exit_code']==0 and not c['timeout'] for c in calls)
    receipt={'status':'pass' if passed else 'fail','expectation':a.expect,'failure':failure,'build_receipt':str(bp),'build_receipt_sha256':sha(bp),'dylib_sha256':sha(lib),'inputs':unchanged,'frozen':{p.name:sha(p) for p in frozen.iterdir()},'compilation':compilation,'simulator_calls':calls,'result':result,'limits':['Only owner MRI worker mask/altstack restored, global dispositions never restored','MAIN/peer masks never restored; ENV/STDIO never restored','Sampling + checkpoints cannot observe infinitely short transient changes','No VM self-signal policy/libc-internal siglongjmp acceptance; no fault injection','No apps/games/devices/performance claim']}
    (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n');print(out/'receipt.json');return 0 if passed else 1
if __name__=='__main__':raise SystemExit(main())
