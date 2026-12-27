#!/usr/bin/env python3
"""Only new profile guard refusals and static v27/v25 domain-link gates."""
import argparse,hashlib,json,shutil,subprocess,sys
from pathlib import Path
HERE=Path(__file__).resolve().parent;MODULE=HERE.parent.parent
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def main():
    ap=argparse.ArgumentParser(description=__doc__);ap.add_argument('--output',type=Path,required=True);a=ap.parse_args();out=a.output.resolve()
    if out.exists():ap.error('New output required')
    out.mkdir(parents=True);frozen=out/'frozen';frozen.mkdir();inputs={};records=[]
    for source in [MODULE/'build.py',MODULE/'verify-signal-domain-link.py',Path(__file__)]:
        source=source.resolve();copy=frozen/source.name;shutil.copy2(source,copy);copy.chmod(copy.stat().st_mode&~0o222);inputs[str(source)]={'beforeSHA256':sha(source),'copy':str(copy),'copySHA256':sha(copy)}
    safety=out/'audit';safety.mkdir();(safety/'sitecustomize.py').write_text('import sys,os\ndef audit(event,args):\n if event=="subprocess.Popen":\n  with open(os.environ["RPGMR_GUARD_AUDIT_LOG"],"a") as f:f.write("FORBIDDEN_PROCESS_SPAWN\\n")\n  raise RuntimeError("FORBIDDEN_PROCESS_SPAWN")\nsys.addaudithook(audit)\n')
    cases=[('worker-masks',['--platform','iphonesimulator','--versions','18','--signal-masks','native','--standard-streams','private','--ruby18-scheduler','cooperative'],'requires worker masks and private standard streams'),('private-stdio',['--platform','iphonesimulator','--versions','18','--signal-masks','worker','--standard-streams','host','--ruby18-scheduler','cooperative'],'requires worker masks and private standard streams'),('scheduler18',['--platform','iphonesimulator','--versions','18','--signal-masks','worker','--standard-streams','private','--ruby18-scheduler','interval'],'require the timer-free cooperative scheduler')]
    modes=[('normal',[],{}),('python-O',['-O'],{}),('env-optimize',[],{'PYTHONOPTIMIZE':'1'})]
    for name,options,message in cases:
      for mode,flags,extra in modes:
        directory=out/(name+'-'+mode);directory.mkdir();destination=Path('/tmp')/('rpgmr-domain-guard-'+out.name+'-'+name+'-'+mode);assert not destination.exists();log=directory/'audit.log';env={'PATH':'/usr/bin:/bin:/usr/sbin:/sbin','PYTHONPATH':str(safety),'PYTHONDONTWRITEBYTECODE':'1','RPGMR_GUARD_AUDIT_LOG':str(log)};env.update(extra)
        command=[sys.executable]+flags+[str(frozen/'build.py'),'--dependencies-root',str(out/'synthetic-empty-dependencies'),'--output',str(destination),'--signal-domain','private','--dry-run']+options
        p=subprocess.run(command,capture_output=True,timeout=15,env=env);(directory/'stdout.txt').write_bytes(p.stdout);(directory/'stderr.txt').write_bytes(p.stderr);records.append({'case':name,'mode':mode,'command':command,'exitCode':p.returncode,'stderr':str(directory/'stderr.txt'),'destination':str(destination),'outputAbsent':not destination.exists(),'subprocessAttempted':log.exists(),'pass_':p.returncode==2 and message in p.stderr.decode(errors='replace') and not destination.exists() and not log.exists()})
    for cohort,versions in [('v27-private-signals-sim-20261002',['18','19','31']),('v25-worker-mask31-sim-20261002',['31'])]:
        root=Path('/tmp/rpgmr-isolated-mri-'+cohort);buildpath=root/'receipt.json';build=json.loads(buildpath.read_text());assert build['status']=='built';inputs[str(buildpath)]={'beforeSHA256':sha(buildpath)}
        for version in versions:
            name=cohort.split('-')[0]+'-ruby'+version;binary=Path(build['results'][version]['dylib']);expected=cohort.startswith('v27');digest=sha(binary);assert digest==build['results'][version]['dylibSHA256'];inputs[str(binary)]={'beforeSHA256':digest};receipt=out/(name+'.verification.json')
            command=[sys.executable,str(frozen/'verify-signal-domain-link.py'),str(binary),'--receipt',str(receipt)];p=subprocess.run(command,capture_output=True,timeout=15,env={'PATH':'/usr/bin:/bin:/usr/sbin:/sbin'});(out/(name+'.stdout.txt')).write_bytes(p.stdout);(out/(name+'.stderr.txt')).write_bytes(p.stderr);gate=json.loads(receipt.read_text());record={'case':name,'command':command,'exitCode':p.returncode,'verification':str(receipt),'binarySHA256':digest,'expectedPass':expected,'observedPass':gate['pass'],'pass_':p.returncode==(0 if expected else 1) and gate['pass']==expected}
            # Independent exports from actual dyld trie, not the verifier's
            # parsed result. Nothing is mapped or executed.
            exports=subprocess.run(['xcrun','dyld_info','-exports',str(binary)],capture_output=True,timeout=15,env={'PATH':'/usr/bin:/bin:/usr/sbin:/sbin'});(out/(name+'.exports.txt')).write_bytes(exports.stdout);text=exports.stdout.decode();api=['_rpgmr_session_signals_'+s for s in ['initialize','enter','leave','disarm','finish']];names=[line.split()[-1] for line in text.splitlines() if line.strip().startswith('0x')];present=[n for n in api if n in names];record.update(independentExports=present,independentExportExitCode=exports.returncode);record['pass_'] &= exports.returncode==0 and (len(present)==5 if expected else len(present)==0)
            if expected:
                original=root/('ruby'+version+'-signal-domain-link.json');old=json.loads(original.read_text());inputs[str(original)]={'beforeSHA256':sha(original)};record['buildLinkReceiptMatching']=old['sha256']==digest and old['pass'] and all(v['pass'] for v in old['checks'].values());record['pass_'] &= record['buildLinkReceiptMatching']
            records.append(record)
    for path,r in inputs.items():r['afterSHA256']=sha(Path(path));r['unchanged']=r['beforeSHA256']==r['afterSHA256']
    good=len(records)==16 and all(r['pass_'] for r in records) and all(r['unchanged'] for r in inputs.values())
    (out/'receipt.json').write_text(json.dumps({'status':'pass' if good else 'fail','scope':__doc__,'inputs':inputs,'records':records,'limits':['No native build/link/load, SDK/git/clang or execution of dylibs','Prerequisite refusals occur before reading empty synthetic dependencies or making output','Three v27 simulator binaries checked statically; no iOS execution or VM/session acceptance','Build v28 device not accessed','The existing broad guard matrix is not rerun']},indent=2)+'\n');print('records',len(records),'pass',sum(r['pass_'] for r in records));print(out/'receipt.json');return 0 if good else 1
if __name__=='__main__':raise SystemExit(main())
