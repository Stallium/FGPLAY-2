#!/usr/bin/env python3
"""Synthetic guard-only receipts. No compilation, real snapshot or runtime."""
import argparse,ast,copy,hashlib,json,os,shutil,subprocess,sys
from pathlib import Path
HERE=Path(__file__).resolve().parent;MODULE=HERE.parent.parent
CASES=['stdio-abi','openssl-core','env-abi','worker-signal-abi','private-signal-domain-abi','private-time-abi','platform','core-sha','env-sha','extension-sha','incomplete-status','missing-version','changed-originals','missing-schema']
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def main():
    ap=argparse.ArgumentParser(description=__doc__);ap.add_argument('--output',type=Path,required=True);ap.add_argument('--cases',nargs='+',choices=CASES,default=CASES);ap.add_argument('--skip-host-control',action='store_true');ap.add_argument('--skip-historical-control',action='store_true');a=ap.parse_args();out=a.output.resolve()
    if out.exists():ap.error('New output required')
    out.mkdir(parents=True);frozen=out/'frozen';frozen.mkdir();inputs={}
    for source in [MODULE/'build-bindings.py',Path(__file__)]:
        p=source.resolve();dest=frozen/p.name;shutil.copy2(p,dest);dest.chmod(dest.stat().st_mode&~0o222);inputs[str(p)]={'beforeSHA256':sha(p),'copy':str(dest),'copySHA256':sha(dest)}
    # Fail safe even if a future guard accidentally admits an invalid receipt.
    # The actual builder remains unmodified: CPython audit vetoes SDK/git/clang
    # child creation before any compiler/tool process could run.
    safety=out/'audit';safety.mkdir();(safety/'sitecustomize.py').write_text('import sys,os\ndef audit(event,args):\n if event=="subprocess.Popen":\n  with open(os.environ["RPGMR_GUARD_AUDIT_LOG"],"a") as f:f.write("FORBIDDEN_PROCESS_SPAWN\\n")\n  raise RuntimeError("FORBIDDEN_PROCESS_SPAWN")\nsys.addaudithook(audit)\n')
    modes=[('normal',[],{}),('python-O',['-O'],{}),('env-optimize',[],{'PYTHONOPTIMIZE':'1'})];cases=a.cases;records=[]
    expected={'stdio-abi':'Private stdio core','openssl-core':'Core built with OpenSSL','env-abi':'ENV-isolated core','worker-signal-abi':'Worker signal masks require','private-signal-domain-abi':'Private signal domain requires','private-time-abi':'Private time/locale requires','platform':'Core platform differs','core-sha':'Core archive SHA mismatch','env-sha':'ENV object SHA mismatch','extension-sha':'Extension archive SHA mismatch','incomplete-status':'Incomplete or changed core receipt','missing-version':'Incomplete or changed core receipt','changed-originals':'Incomplete or changed core receipt','missing-schema':'KeyError','missing-host':'Missing permanent host framework'}
    for version in ['18','19','31']:
      for case in cases:
       for mode,flags,extraenv in modes:
        childroot=out/(version+'-'+case+'-'+mode);childroot.mkdir();snapshot=childroot/'synthetic-snapshot';snapshot.mkdir();corepaths={};baseline={}
        for v in ['18','19','31']:
            core=childroot/('fake-core'+v);(core/('ruby'+v)).mkdir(parents=True)
            corefile=core/('ruby'+v)/'fixture-core.a';envfile=core/'session-environment.o';extfile=core/'fixture-extension.a'
            for p,label in [(corefile,'SYNTHETIC CORE'),(envfile,'SYNTHETIC ENV'),(extfile,'SYNTHETIC EXTENSION')]:p.write_bytes((label+' '+v+'\n').encode())
            baseline[v]={'status':'built','results':{v:{'coreTarget':corefile.name,'coreSHA256':sha(corefile),'environmentObjectSHA256':sha(envfile),'staticExtensionArchive':str(extfile),'staticExtensionSHA256':sha(extfile)}},'originalsHashUnchanged':True,'environmentIsolationABI':1,'standardStreamsABI':0,'openSSL':'none','platform':'iphonesimulator'};corepaths[v]=core
        changed=baseline[version];result=changed['results'][version]
        if case=='stdio-abi':changed['standardStreamsABI']=1
        elif case=='openssl-core':changed.pop('openSSL')
        elif case=='env-abi':changed['environmentIsolationABI']=0
        elif case=='worker-signal-abi':changed['workerSignalMaskABI']=1
        elif case=='private-signal-domain-abi':changed['privateSignalDomainABI']=1
        elif case=='private-time-abi':changed['privateTimeLocaleABI']=1
        elif case=='platform':changed['platform']='iphoneos'
        elif case=='core-sha':result['coreSHA256']='0'*64
        elif case=='env-sha':result['environmentObjectSHA256']='0'*64
        elif case=='extension-sha':result['staticExtensionSHA256']='0'*64
        elif case=='incomplete-status':changed['status']='prepared-only'
        elif case=='missing-version':changed['results']={}
        elif case=='changed-originals':changed['originalsHashUnchanged']=False
        elif case=='missing-schema':baseline[version]={}
        for v,p in corepaths.items():(p/'receipt.json').write_text(json.dumps(baseline[v],indent=2)+'\n')
        argv=[sys.executable]+flags+[frozen/'build-bindings.py','--snapshot',snapshot]+[x for v in ['18','19','31'] for x in ['--mri'+v+'-build',corepaths[v]]]
        log=childroot/'audit.log';env={'PATH':'/usr/bin:/bin:/usr/sbin:/sbin','PYTHONPATH':str(safety),'PYTHONDONTWRITEBYTECODE':'1','RPGMR_GUARD_AUDIT_LOG':str(log)};env.update(extraenv)
        before={str(p):sha(p) for p in childroot.rglob('*') if p.is_file()};p=subprocess.run(list(map(str,argv)),capture_output=True,timeout=15,env=env)
        (childroot/'stdout.txt').write_bytes(p.stdout);(childroot/'stderr.txt').write_bytes(p.stderr)
        outputs=[snapshot/'SessionFrameworks',snapshot/'DeviceSessionFrameworks'];unchanged=all(Path(q).is_file() and sha(Path(q))==h for q,h in before.items());absent=not any(x.exists() for x in outputs);spawned=log.exists()
        r={'version':version,'case':case,'mode':mode,'command':list(map(str,argv)),'exitCode':p.returncode,'stderr':str(childroot/'stderr.txt'),'outputAbsent':absent,'inputsUnchanged':unchanged,'subprocessAttempted':spawned,'pass_':p.returncode!=0 and expected[case] in p.stderr.decode(errors='replace') and absent and unchanged and not spawned};records.append(r)
    # All three synthetic receipts pass preceding guards; missing host is the
    # final refusal and also must precede creating the output directory.
    for mode,flags,extraenv in ([] if a.skip_host_control else modes):
        root=out/('missing-host-'+mode);root.mkdir();snap=root/'synthetic-snapshot';snap.mkdir();corepaths={}
        for v in ['18','19','31']:
            # Rebuild a clean receipt from owned bytes, independently of which
            # mutated selectors were requested for this supplement.
            dest=root/('fake-core'+v);(dest/('ruby'+v)).mkdir(parents=True);corefile=dest/('ruby'+v)/'fixture-core.a';envfile=dest/'session-environment.o';ext=dest/'fixture-extension.a'
            for p,label in [(corefile,'SYNTHETIC CORE'),(envfile,'SYNTHETIC ENV'),(ext,'SYNTHETIC EXTENSION')]:p.write_bytes((label+' '+v+'\n').encode())
            d={'status':'built','results':{v:{'coreTarget':corefile.name,'coreSHA256':sha(corefile),'environmentObjectSHA256':sha(envfile),'staticExtensionArchive':str(ext),'staticExtensionSHA256':sha(ext)}},'originalsHashUnchanged':True,'environmentIsolationABI':1,'standardStreamsABI':0,'openSSL':'none','platform':'iphonesimulator'};(dest/'receipt.json').write_text(json.dumps(d)+'\n');corepaths[v]=dest
        argv=[sys.executable]+flags+[frozen/'build-bindings.py','--snapshot',snap]+[x for v in ['18','19','31'] for x in ['--mri'+v+'-build',corepaths[v]]]
        log=root/'audit.log';env={'PATH':'/usr/bin:/bin:/usr/sbin:/sbin','PYTHONPATH':str(safety),'PYTHONDONTWRITEBYTECODE':'1','RPGMR_GUARD_AUDIT_LOG':str(log)};env.update(extraenv);p=subprocess.run(list(map(str,argv)),capture_output=True,timeout=15,env=env);(root/'stdout.txt').write_bytes(p.stdout);(root/'stderr.txt').write_bytes(p.stderr);absent=not(snap/'SessionFrameworks').exists() and not(snap/'DeviceSessionFrameworks').exists();records.append({'case':'missing-host','mode':mode,'command':list(map(str,argv)),'exitCode':p.returncode,'stderr':str(root/'stderr.txt'),'outputAbsent':absent,'subprocessAttempted':log.exists(),'pass_':p.returncode!=0 and expected['missing-host'] in p.stderr.decode(errors='replace') and absent and not log.exists()})
    # Historical assert guard is isolated from its old builder's side effects.
    old=MODULE.parents[2]/'output/bloque2-resume-2026-10-02/openssl-cpuid-link/static-gates-run-1/frozen/build-bindings.py'
    controls=[]
    if old.is_file() and not a.skip_historical_control:
        oldcopy=frozen/'old-build-bindings.py';shutil.copy2(old,oldcopy);oldcopy.chmod(oldcopy.stat().st_mode&~0o222);tree=ast.parse(oldcopy.read_text());node=next(n for n in ast.walk(tree) if isinstance(n,ast.Assert) and 'explicitOpenSSLCPUIDABI' in ast.unparse(n));probe=out/'old-assert-only.py';probe.write_text("receipt={'explicitOpenSSLCPUIDABI':1}\n"+ast.unparse(node)+"\nprint('OLD_ASSERT_BYPASSED')\n")
        for mode,flags,extraenv in modes:
            env={'PATH':'/usr/bin:/bin'};env.update(extraenv);p=subprocess.run([sys.executable]+flags+[str(probe)],capture_output=True,timeout=15,env=env);(out/('old-'+mode+'.stderr.txt')).write_bytes(p.stderr);(out/('old-'+mode+'.stdout.txt')).write_bytes(p.stdout);controls.append({'mode':mode,'exitCode':p.returncode,'bypassed':b'OLD_ASSERT_BYPASSED' in p.stdout,'expected':mode!='normal','pass_':(p.returncode!=0 if mode=='normal' else p.returncode==0 and b'OLD_ASSERT_BYPASSED' in p.stdout),'oldSourceSHA256':sha(oldcopy)})
    for path,r in inputs.items():r['afterSHA256']=sha(Path(path));r['unchanged']=r['beforeSHA256']==r['afterSHA256']
    good=len(records)==len(cases)*9+(0 if a.skip_host_control else 3) and all(r['pass_'] for r in records) and all(r['pass_'] for r in controls) and all(r['unchanged'] for r in inputs.values())
    (out/'receipt.json').write_text(json.dumps({'status':'pass' if good else 'fail','scope':__doc__,'inputs':inputs,'records':records,'oldAssertControl':controls,'limits':['Fake core/object/extension files are text with pinned SHA, not usable native artifacts','No positive admission or bindings compilation tested; missing-host control proves the final refusal before output','CPython audit veto prevents tools/compilers even if a future invalid case passes its earlier guard','Historical guard control is only the exact old assert; never executes the old builder']},indent=2)+'\n');print('records',len(records),'pass',sum(x['pass_'] for x in records),'oldcontrols',controls);print(out/'receipt.json');return 0 if good else 1
if __name__=='__main__':raise SystemExit(main())
