#!/usr/bin/env python3
"""Real broker + image action table + dispatcher; standalone ARM64 Mac children."""
from pathlib import Path
import argparse,hashlib,json,platform,shutil,subprocess,time
HERE=Path(__file__).resolve().parent;MODULE=HERE.parents[1]
CASES=['one-arg-wake-self','siginfo-altstack','mask-deferred','mask-nodefer','mask-explicit-nodefer','reentrant-action-exchange','reset-hand','longjmp-savemask','unsupported-restart','unsupported-vtalrm-onstack','dfl-ign-direct','invalid-signal']
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def main():
    ap=argparse.ArgumentParser(description=__doc__);ap.add_argument('--output',required=True,type=Path)
    ap.add_argument('--cases',nargs='+',choices=CASES,default=CASES,help='Explicit independent subset; never changes any case gate')
    args=ap.parse_args();out=args.output.resolve()
    if out.exists():ap.error('Output must be new')
    if platform.system()!='Darwin' or platform.machine()!='arm64':ap.error('Real native ARM64 Darwin target required')
    out.mkdir(parents=True);frozen=out/'frozen';frozen.mkdir()
    sources=[MODULE/n for n in ['session-signal-dispatch.h','session-signal-dispatch.c','session-signal-actions.h','session-signal-actions.c']]+[MODULE/'app'/n for n in ['session-signal-broker.h','session-signal-broker.c']]+[HERE/n for n in ['host.c','run.py','README.md']]
    before={str(p):sha(p) for p in sources}
    for p in sources:shutil.copy2(p,frozen/p.name)
    calls=[];cases=[];failure=None
    def call(command,tag,timeout=15):
        start=time.monotonic()
        try:r=subprocess.run([str(x) for x in command],capture_output=True,timeout=timeout);code=r.returncode;stdout=r.stdout;stderr=r.stderr;timed=False
        except subprocess.TimeoutExpired as e:code=None;stdout=e.stdout or b'';stderr=e.stderr or b'';timed=True
        (out/(tag+'.stdout.txt')).write_bytes(stdout);(out/(tag+'.stderr.txt')).write_bytes(stderr)
        result={'command':[str(x) for x in command],'exit_code':code,'timeout':timed,'seconds':round(time.monotonic()-start,3),'stdout':tag+'.stdout.txt','stderr':tag+'.stderr.txt'};calls.append(result);return result,stdout.decode(errors='replace')
    executable=out/'dispatch-native'
    try:
        build,_=call(['xcrun','clang','-arch','arm64','-std=c11','-O2','-g','-Wall','-Wextra','-I'+str(frozen),frozen/'host.c',frozen/'session-signal-dispatch.c',frozen/'session-signal-actions.c',frozen/'session-signal-broker.c','-o',executable],'build')
        if build['exit_code']!=0 or build['timeout']:raise RuntimeError('Compilation failed')
        for case in args.cases:
            result,text=call([executable,case],case)
            passed=result['exit_code']==0 and not result['timeout'] and 'DISPATCH_CASE '+case+' PASS ' in text and 'WORKER_GATE mask=preserved altstack=preserved leases=0' in text
            cases.append({'case':case,'pass':passed,**result});print(('PASS' if passed else 'FAIL')+' '+case,flush=True)
            if not passed:raise RuntimeError('First behavioral failure, preserve and report root')
    except Exception as e:failure=repr(e)
    inputs={p:{'before':v,'after':sha(Path(p)),'unchanged':v==sha(Path(p))} for p,v in before.items()}
    passed=not failure and len(cases)==len(args.cases) and all(c['pass'] for c in cases) and all(x['unchanged'] for x in inputs.values())
    receipt={'status':'pass' if passed else 'fail','scope':'Standalone native ARM64 Mac child, real unmodified broker/actions/dispatch sources','requested_cases':args.cases,'full_default_cohort':args.cases==CASES,'failure':failure,'cases':cases,'calls':calls,'inputs':inputs,'frozen':{p.name:sha(p) for p in frozen.iterdir()},'executable_sha256':sha(executable) if executable.exists() else None,'limits':['No MRI/app/simulator/game/user data','Plain only: sanitizer-owned kernel fault slots are not overwritten','Recoverable raised fatal signals only; no real memory/CPU fault','Fatal callback always uses available worker altstack even without native SA_ONSTACK: explicit candidate contract','SA_RESTART not emulated; rejected','Lease count plus joined worker only in this fixture, not a complete production unload gate','Permanent broker keeps one host-owned TLS key; resource baseline taken after installation']}
    (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n');print(receipt['status'],out/'receipt.json');return 0 if passed else 1
if __name__=='__main__':raise SystemExit(main())
