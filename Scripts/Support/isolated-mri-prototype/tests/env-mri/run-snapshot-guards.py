#!/usr/bin/env python3
"""Bounded pure MRI snapshot-owner probe; MRI19 requires validated v18 encodings."""
from pathlib import Path
import argparse,datetime,hashlib,json,os,platform,re,shutil,signal,subprocess,time
HERE=Path(__file__).resolve().parent
SIM='F4AA533F-B05E-4326-B1FC-37AEBF751939'
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def call(argv,log,timeout=30):
    start=time.monotonic();env={'PATH':'/usr/bin:/bin:/usr/sbin:/sbin'}
    proc=subprocess.Popen(list(map(str,argv)),stdout=subprocess.PIPE,stderr=subprocess.PIPE,start_new_session=True,env=env)
    timed=False
    try:stdout,stderr=proc.communicate(timeout=timeout)
    except subprocess.TimeoutExpired:
        timed=True;os.killpg(proc.pid,signal.SIGKILL);stdout,stderr=proc.communicate()
    log.with_suffix('.stdout.txt').write_bytes(stdout);log.with_suffix('.stderr.txt').write_bytes(stderr)
    return {'command':list(map(str,argv)),'exit_code':proc.returncode,'timed_out':timed,'seconds':round(time.monotonic()-start,3),'stdout':str(log.with_suffix('.stdout.txt')),'stderr':str(log.with_suffix('.stderr.txt'))}
def inspect(result):
    text=Path(result['stdout']).read_text(errors='replace')
    guards=[{'case':int(c),'live':int(l),'ceiling':int(m),'state':int(s),'clean':int(g)} for c,l,m,s,g in re.findall(r'^SNAPSHOT_GUARD case=(\d+) live=(\d+) ceiling=(\d+) state=(\d+) clean=(\d+)$',text,re.M)]
    disposal=re.findall(r'^SNAPSHOT_GUARD_DISPOSE live=(\d+) cleanup=(\d+)$',text,re.M)
    resources=re.findall(r'^RESOURCE_GATE cycle=(\d+) clean=(\d+) threadsDelta=(-?\d+) fdsDelta=(-?\d+) tlsLost=(-?\d+)$',text,re.M)
    signals=re.findall(r'^HOST_SIGNAL_CONTEXT_GATE stage=(\S+) clean=(\d+) .+$',text,re.M)
    unloads=re.findall(r'^UNLOAD cycle=(\d+) dlclose=(\d+) noLoad=(\d+) rubyImages=(\d+)$',text,re.M)
    expected={0:0,1:0,2:4,3:4}
    good=result['exit_code']==0 and not result['timed_out'] and len(guards)==4 and {g['case'] for g in guards}==set(expected)
    good=good and all(g['ceiling']==expected[g['case']] and g['live']<=g['ceiling'] and g['state']==0 and g['clean']==1 for g in guards)
    good=good and disposal==[('0','0')] and resources==[('0','1','0','0','0')] and unloads==[('0','0','0','0')]
    good=good and signals==[('before-dispose','1'),('after-dispose','1')] and bool(re.search(r'^SNAPSHOT_GUARD_RESULT PASS$',text,re.M))
    result.update(pass_=bool(good),guards=guards,disposal=disposal,resourceGates=resources,signalGates=signals,unloads=unloads)
    return result

def main():
    ap=argparse.ArgumentParser(description=__doc__);ap.add_argument('--build-receipt',required=True,type=Path);ap.add_argument('--output',required=True,type=Path);ap.add_argument('--simulator',default=SIM);ap.add_argument('--variants',nargs='+',choices=['18','19','31'],default=['18','31']);ap.add_argument('--iterations',type=int,choices=[1000,10000],default=1000);ap.add_argument('--previous-pass-receipt',type=Path,help='Required for10000: same core input and selected MRI versions passed1000');ap.add_argument('--encoding19-semantics-receipt',type=Path);ap.add_argument('--encoding19-capabilities-receipt',type=Path);args=ap.parse_args()
    if len(args.variants)!=len(set(args.variants)):ap.error('Duplicate variants refused')
    if args.simulator!=SIM:ap.error('Only the assigned technical simulator is permitted')
    if platform.machine()!='arm64':ap.error('Assigned core receipt requires arm64 host')
    out=args.output.resolve()
    if out.exists():ap.error('Output must be new')
    buildpath=args.build_receipt.resolve();build=json.loads(buildpath.read_text())
    if build.get('status')!='built' or build.get('platform')!='iphonesimulator' or not set(args.variants)<=set(build['results']):ap.error('Built simulator receipt must include selected versions')
    prerequisites=[]
    if '19' in args.variants:
        allowed=Path('/tmp/rpgmr-isolated-mri-v18-encoding19-sim-20261002/receipt.json').resolve()
        if buildpath!=allowed:ap.error('MRI19 only permitted from exact validated v18 encoding build')
        record=build['results']['19'];libpath=str(Path(record['dylib']).resolve());expected=record['dylibSHA256']
        archive=Path(record['staticExtensionArchive']);encReceipt=buildpath.parent/'encodings19/receipt.json'
        if archive.name!='libruby19-ext-with-encodings.a' or sha(archive)!=record['staticExtensionSHA256'] or sha(encReceipt)!=record['encodingBuildReceiptSHA256']:ap.error('MRI19 static encoding archive/recipe mismatch')
        for kind,path in [('semantics',args.encoding19_semantics_receipt),('capabilities',args.encoding19_capabilities_receipt)]:
            if not path:ap.error('MRI19 requires both explicit PASS prerequisite receipts')
            path=path.resolve();prior=json.loads(path.read_text());lib=prior.get('inputs',{}).get(libpath,{})
            if prior.get('status')!='pass' or prior.get('failure') is not None or prior.get('core_build_receipt_sha256')!=sha(buildpath) or lib.get('before')!=expected or lib.get('after')!=expected or not lib.get('unchanged'):ap.error('MRI19 prerequisite PASS/hash mismatch: '+kind)
            if kind=='semantics' and (not prior.get('requested_reentry') or len(prior.get('records',[]))!=15 or any(not r.get('pass') or r.get('version')!='19' or r.get('library_sha256')!=expected for r in prior['records'])):ap.error('MRI19 requires semantics plus14 reentry PASS with same library')
            if kind=='capabilities' and not prior.get('result',{}).get('pass'):ap.error('MRI19 capabilities result must PASS')
            prerequisites.append({'kind':kind,'path':str(path),'sha256':sha(path),'librarySHA256':expected})
        prerequisites.append({'kind':'encoding-static-build','path':str(encReceipt),'sha256':sha(encReceipt),'librarySHA256':expected})
    scaleApproval=None
    if args.iterations==10000:
        if not args.previous_pass_receipt:ap.error('10000 requires completed1000 pass receipt')
        priorPath=args.previous_pass_receipt.resolve();prior=json.loads(priorPath.read_text())
        if prior.get('status')!='pass' or prior.get('iterations',1000)!=1000 or {r['version'] for r in prior['records']}!=set(args.variants):ap.error('All selected1000 MRI cases must pass before scaling')
        if prior['inputs'][str(buildpath)]['sha256']!=sha(buildpath):ap.error('Build receipt changed since1000')
        if any(r['librarySHA256']!=build['results'][r['version']]['dylibSHA256'] for r in prior['records']):ap.error('MRI libraries differ from1000')
        tenfoldEstimate=max(r['seconds'] for r in prior['records'])*10
        if tenfoldEstimate>=30:ap.error('Conservative tenfold duration estimate exceeds30s; ask coordinator')
        scaleApproval={'path':str(priorPath),'sha256':sha(priorPath),'tenfoldDurationEstimateSeconds':tenfoldEstimate,'note':'Heuristic admission estimate only; actual process still killed at30s'}
    out.mkdir(parents=True);frozen=out/'frozen';(frozen/'tests/env-mri').mkdir(parents=True);(frozen/'libraries').mkdir();(frozen/'core-inputs').mkdir()
    inputs={};pins=[];calls=[];records=[];compilation=None;failure=None;booted=False;device=None;reconstruction=None
    def freeze(source,dest,expected=None):
        source=Path(source).resolve();actual=sha(source)
        if expected is not None and actual!=expected:raise RuntimeError('Source/artifact pin mismatch: '+str(source))
        dest.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(source,dest)
        if sha(dest)!=actual:raise RuntimeError('Frozen copy mismatch: '+str(source))
        inputs[str(source)]={'sha256':actual,'frozen':str(dest),'frozenSHA256':sha(dest)}
        pins.append({'path':str(source),'expected':expected,'actual':actual,'frozen':str(dest),'pass':expected is None or expected==actual})
    try:
        freeze(buildpath,frozen/'core-build-receipt.json')
        freeze(HERE/'snapshot-guard-host.c',frozen/'tests/env-mri/snapshot-guard-host.c')
        freeze(HERE.parent/'mri-fixture-host.c',frozen/'tests/mri-fixture-host.c')
        freeze(Path(__file__),frozen/'tests/env-mri/run-snapshot-guards.py')
        for prerequisite in prerequisites:freeze(prerequisite['path'],frozen/'prerequisites'/(prerequisite['kind']+'.json'),prerequisite['sha256'])
        for name,expected in build['inputSHA256'].items():freeze(buildpath.parent/'inputs'/name,frozen/'core-inputs'/name,expected)
        libraries={}
        for version in args.variants:
            r=build['results'][version];library=frozen/'libraries'/('ruby'+version+'-session-zone.dylib')
            freeze(r['dylib'],library,r['dylibSHA256']);libraries[version]=library
            for relative,expected in r['patchedSHA256'].items():freeze(buildpath.parent/('ruby'+version)/relative,frozen/('ruby'+version)/relative,expected)
            # Preserve verification metadata of core/extension input archives without copying caches.
            for p,expected in [(buildpath.parent/('ruby'+version)/r['coreTarget'],r['coreSHA256']),(Path(r['staticExtensionArchive']),r['staticExtensionSHA256'])]:
                actual=sha(p);pins.append({'path':str(p),'expected':expected,'actual':actual,'pass':actual==expected,'copied':False})
                if actual!=expected:raise RuntimeError('Archive pin mismatch: '+str(p))
                inputs[str(p)]={'sha256':actual,'frozen':None,'frozenSHA256':None}
        if args.iterations==10000:
            fixture=frozen/'tests/env-mri/snapshot-guard-host.c';text=fixture.read_text();old='1000.times';new='10000.times'
            if text.count(old)!=3:raise RuntimeError('Scale requires exactly three unchanged1000.times tokens')
            reconstruction={'scope':'owned frozen fixture only','beforeSHA256':sha(fixture),'replacement':{'before':old,'after':new,'count':3}}
            fixture.write_text(text.replace(old,new));reconstruction['afterSHA256']=sha(fixture)
            inputs[str((HERE/'snapshot-guard-host.c').resolve())]['frozenSHA256']=sha(fixture)
        # Seal the independent test inputs, never the original source/build paths.
        for file in frozen.rglob('*'):
            if file.is_file():file.chmod(file.stat().st_mode & ~0o222)
        host=out/'snapshot-guard-host'
        compilation=call(['xcrun','--sdk','iphonesimulator','clang','-target','arm64-apple-ios18.0-simulator','-g','-O0','-Wall','-Wextra',frozen/'tests/env-mri/snapshot-guard-host.c','-o',host],out/'host-build')
        if compilation['exit_code']!=0 or compilation['timed_out']:raise RuntimeError('Fixture host compilation failed')
        inventory=json.loads(subprocess.check_output(['xcrun','simctl','list','devices','-j']))
        device=next(d for values in inventory['devices'].values() for d in values if d['udid']==SIM)
        if device['state']!='Shutdown':raise RuntimeError('Assigned simulator not Shutdown; refusing takeover')
        boot=call(['xcrun','simctl','boot',SIM],out/'simulator-boot');calls.append(boot);booted=boot['exit_code']==0
        if not booted:raise RuntimeError('Simulator boot failed')
        wait=call(['xcrun','simctl','bootstatus',SIM,'-b'],out/'simulator-bootstatus',timeout=60);calls.append(wait)
        if wait['exit_code']!=0 or wait['timed_out']:raise RuntimeError('Simulator bootstatus failed')
        for version in args.variants:
            result=inspect(call(['xcrun','simctl','spawn',SIM,host,libraries[version]],out/('ruby'+version),timeout=30));result.update(version=version,library=str(libraries[version]),librarySHA256=sha(libraries[version]));records.append(result)
            print(('PASS' if result['pass_'] else 'FAIL')+' MRI'+version+' '+json.dumps(result['guards']),flush=True)
            if not result['pass_']:raise RuntimeError('Guard case/gate failed; cohort stopped before next MRI')
    except Exception as error:failure=str(error)
    finally:
        if booted:calls.append(call(['xcrun','simctl','shutdown',SIM],out/'simulator-shutdown'))
    for path,record in inputs.items():
        record.update(afterSHA256=sha(Path(path)),unchanged=sha(Path(path))==record['sha256'])
        if record['frozen']:record.update(frozenAfterSHA256=sha(Path(record['frozen'])),frozenUnchanged=sha(Path(record['frozen']))==record['frozenSHA256'])
    good=not failure and len(records)==len(args.variants) and all(r['pass_'] for r in records) and all(x['unchanged'] and x.get('frozenUnchanged',True) for x in inputs.values()) and all(c['exit_code']==0 and not c['timed_out'] for c in calls)
    receipt={'createdUTC':datetime.datetime.now(datetime.timezone.utc).isoformat(),'status':'pass' if good else 'fail','failure':failure,'scope':'pure simulator selected MRI native snapshot count probe, no app/game/user paths/device','coreBuildReceipt':str(buildpath),'variants':args.variants,'iterations':args.iterations,'MRI19Prerequisites':prerequisites,'scaleAdmission':scaleApproval,'reconstruction':reconstruction,'pins':pins,'inputs':inputs,'build':compilation,'hostSHA256':sha(out/'snapshot-guard-host') if (out/'snapshot-guard-host').exists() else None,'simulator':SIM,'initialSimulator':device,'simulatorCalls':calls,'records':records,'limits':['MRI19 admitted only by exact v18 encoding build and matching semantics/capabilities PASS receipts','Each version process has a30s timeout containing all four ordered guard steps in one VM; no per-step fresh VM','Exception/break live read count<=4 is a conservative-stack allowance, not zero retention before final disposal','Only repeated generic ENV operations and synthetic Ruby exceptions/breaks; no app/game/device integration','Resource and signal gates remain mandatory and no failed gate is waived','On timeout the spawned helper cohort is stopped and the owned simulator is shut down','Scale compares sampled live read counts after final GC; it is not a byte-level or peak-memory bound','MRI libraries reused bit-identically from one build receipt, never rebuilt by this runner']}
    (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n');print('Receipt '+str(out/'receipt.json'));return 0 if good else 1
if __name__=='__main__':raise SystemExit(main())
