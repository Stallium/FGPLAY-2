#!/usr/bin/env python3
"""MRI19 worker lifecycle + private STDIO A/B; explicit coordinated execution."""
import argparse, difflib, importlib.util, json, platform, re, shutil, subprocess
from pathlib import Path
HERE=Path(__file__).resolve().parent
STDIO=HERE.parent/'stdio-mri'
spec=importlib.util.spec_from_file_location('stdio_runner',STDIO/'run.py')
module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module)
sha,call=module.sha,module.call

def transform(base):
    substitutions=[
      ('int main(int argc,char **argv) {','#include "tls-control.h"\nint main(int argc,char **argv) {'),
      ('REQUIRE(argc==4);','REQUIRE(argc==5);'),
      ('char *fixture=source(argv[3],0);REQUIRE(fixture);','char *fixture=source(argv[3],0);REQUIRE(fixture);\n    char *workers=source(argv[4],0);REQUIRE(workers);'),
      ('baselineResource=metrics("host-baseline",0);','REQUIRE(!pthread_key_create(&controlKey,hostDestructor));\n    baselineResource=metrics("host-baseline",0);'),
      ('if(!failed&&!evalStep(&api,fixture,"fixture-loaded"))failed=1;',
       'prepareWorkerAPI(image,&api);\n        if(!failed&&!evalStep(&api,fixture,"fixture-loaded"))failed=1;\n        if(!failed&&!evalStep(&api,workers,"workers-loaded"))failed=1;\n        if(!failed&&!evalStep(&api,"RPGMRWorkersFixture.run; RPGMRWorkersFixture.live","workers-run"))failed=1;'),
      ('if(!hostGate("before-cleanup"))failed=1;',
       'if(!failed&&!evalStep(&api,"RPGMRWorkersFixture.arm_tls","workers-tls"))failed=1;\n        REQUIRE(!failed);startControl();\n        if(!hostGate("before-cleanup"))failed=1;'),
      ('if(cleanupResult||!hostGate("after-zone-dispose"))failed=1;',
       'report_printf("WORKER_CLEANUP cycle=%d returnedBlocked=%d pendingAPI=%d pending=%u\\n",cycle,returnedBlocked,pendingCount!=NULL,pendingCount?pendingCount():0);\n        if((pendingCount&&pendingCount()!=0)||cleanupResult||!hostGate("after-zone-dispose"))failed=1;'),
    ]
    for old,new in substitutions:
        if base.count(old)!=1:raise ValueError('Source extraction anchor not unique: '+old)
        base=base.replace(old,new)
    return base

def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--build-receipt',required=True,type=Path);ap.add_argument('--output',required=True,type=Path)
    ap.add_argument('--expect',choices=['wait','early'],default='wait');ap.add_argument('--execute-confirmed',action='store_true')
    a=ap.parse_args()
    if not a.execute_confirmed:ap.error('Exact build confirmation required')
    if a.output.exists():ap.error('New evidence directory required')
    buildpath=a.build_receipt.resolve();build=json.loads(buildpath.read_text());record=build['results']['19']
    if build.get('status')!='built' or build.get('platform')!='iphonesimulator' or build.get('standardStreamsABI')!=1 or build.get('environmentIsolationABI')!=1:ap.error('Built ENV1/STDIO1 simulator MRI19 required')
    out=a.output.resolve();out.mkdir(parents=True);frozen=out/'frozen';frozen.mkdir()
    paths=[HERE/'fixture.rb',HERE/'tls-control.h',HERE/'run.py',HERE/'EXPECTATIONS.md',STDIO/'host.c',STDIO/'fixture.rb',STDIO/'run.py',HERE.parent/'mri-fixture-host.c',buildpath]
    before={str(p):sha(p) for p in paths}
    for p in paths:
        name='stdio-'+p.name if p.parent==STDIO else ('core-build-receipt.json' if p==buildpath else p.name)
        shutil.copy2(p,frozen/name)
    for name,digest in build['inputSHA256'].items():
        p=buildpath.parent/'inputs'/name
        if sha(p)!=digest:ap.error('Input pin mismatch '+name)
        before[str(p)]=sha(p)
    lib=Path(record['dylib'])
    if sha(lib)!=record['dylibSHA256']:ap.error('Dylib pin mismatch')
    before[str(lib)]=sha(lib)
    original=(STDIO/'host.c').read_text();generated=transform(original);(frozen/'generated-host.c').write_text(generated)
    (frozen/'host-transform.diff').write_text(''.join(difflib.unified_diff(original.splitlines(True),generated.splitlines(True),fromfile='stdio-mri/host.c',tofile='generated-host.c')))
    host=out/'worker-host'
    compilation=call(['xcrun','--sdk','iphonesimulator','clang','-target',platform.machine()+'-apple-ios18.0-simulator','-g','-O0','-Wall','-Wextra',frozen/'generated-host.c','-o',host],out/'host-build')
    simcalls=[];result=None;failure=None;booted=False
    try:
        if compilation['exit_code'] or compilation['timeout']:raise RuntimeError('Host compilation failed')
        inventory=json.loads(subprocess.check_output(['xcrun','simctl','list','devices','-j']))
        state=next(d['state'] for g in inventory['devices'].values() for d in g if d['udid']==module.SIMULATOR)
        if state!='Shutdown':raise RuntimeError('Assigned simulator not Shutdown')
        b=call(['xcrun','simctl','boot',module.SIMULATOR],out/'simulator-boot');simcalls.append(b);booted=b['exit_code']==0
        if not booted:raise RuntimeError('Boot failed')
        r=call(['xcrun','simctl','bootstatus',module.SIMULATOR,'-b'],out/'simulator-ready',60);simcalls.append(r)
        if r['exit_code'] or r['timeout']:raise RuntimeError('Readiness failed')
        work=out/'MRI19';work.mkdir()
        raw=call(['xcrun','simctl','spawn',module.SIMULATOR,host,lib,work,frozen/'stdio-fixture.rb',frozen/'fixture.rb'],work/'process')
        result=module.inspect(raw,work)
        text=Path(raw['stdout']).read_text(errors='replace')
        # Existing inspector expects 22 STDIO evals; this adds exactly 6 worker
        # evals. Feed its unchanged contract only the original eval records.
        filtered=re.sub(r'^STDIO_EVAL stage=workers-(?:loaded|run|tls) state=\d+\n','',text,flags=re.M)
        filteredpath=work/'stdio-only-inspection.txt';filteredpath.write_text(filtered)
        scoped=dict(raw);scoped['stdout']=str(filteredpath)
        result['stdio_regression']=module.inspect(scoped,work)
        result['worker_checks']={s:re.findall(r'^WORKER_CHECK (\S+) (PASS|FAIL)$',(work/s/'worker-results').read_text(),re.M) for s in ['A','B'] if (work/s/'worker-results').exists()}
        result['worker_evals']=re.findall(r'^STDIO_EVAL stage=(workers-\S+) state=(\d+)$',text,re.M)
        result['tls']=re.findall(r'^TLS_CLEANUP returnedWhileBlocked=(\d) elapsedMS=([0-9.]+) releaseMS=([0-9.]+) destructorComplete=(\d) hostThreadsClean=(\d)$',text,re.M)
        result['cleanup_workers']=re.findall(r'^WORKER_CLEANUP cycle=(\d) returnedBlocked=(\d) pendingAPI=(\d) pending=(\d+)$',text,re.M)
        wanted='0' if a.expect=='wait' else '1'
        workerpass=len(result['worker_checks'])==2 and all(len(c)==9 and all(v=='PASS' for _,v in c) for c in result['worker_checks'].values())
        tlspass=len(result['tls'])==2 and all(v[0]==wanted and v[3:]==('1','1') for v in result['tls'])
        pendingpass=len(result['cleanup_workers'])==2 and all(v[2:] == (('1','0') if a.expect=='wait' else ('0','0')) for v in result['cleanup_workers'])
        result['pass']=bool(result['stdio_regression']['pass'] and workerpass and tlspass and pendingpass and len(result['worker_evals'])==6 and all(v=='0' for _,v in result['worker_evals']))
        if not result['pass']:raise RuntimeError('Behavioral/resource gate failed; no waiver')
    except Exception as e:failure=repr(e)
    finally:
        if booted:simcalls.append(call(['xcrun','simctl','shutdown',module.SIMULATOR],out/'simulator-shutdown'))
        inventory=json.loads(subprocess.check_output(['xcrun','simctl','list','devices','-j']))
        final=next(d for g in inventory['devices'].values() for d in g if d['udid']==module.SIMULATOR)
        (out/'simulator-final-state.json').write_text(json.dumps(final,indent=2)+'\n')
    unchanged={p:{'before':h,'after':sha(Path(p)),'unchanged':h==sha(Path(p))} for p,h in before.items()}
    passed=not failure and result and result['pass'] and all(x['unchanged'] for x in unchanged.values()) and all(c['exit_code']==0 and not c['timeout'] for c in simcalls)
    receipt={'status':'pass' if passed else 'fail','expectation':a.expect,'failure':failure,'scope':'Pure MRI19 A/B workers + host TLS destructor + 80 STDIO checks','build_receipt':str(buildpath),'build_receipt_sha256':sha(buildpath),'dylib_sha256':sha(lib),'inputs':unchanged,'frozen':{p.name:sha(p) for p in frozen.iterdir()},'compilation':compilation,'simulator_calls':simcalls,'result':result,'limits':['Host TLS safety barrier before zone/image disposal even for negative','Shared helper restores signals; no signal isolation claim','VM destruction order pinned by source, not instrumented internally','No apps/games/devices/performance claim']}
    (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n');print(out/'receipt.json');return 0 if passed else 1
if __name__=='__main__':raise SystemExit(main())
