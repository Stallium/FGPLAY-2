#!/usr/bin/env python3
"""Close the preserved control error without repeating twelve passing cases."""
import argparse, datetime, hashlib, json, os, re, shutil, signal, subprocess, time
from pathlib import Path
def sha(p): return hashlib.sha256(p.read_bytes()).hexdigest()
def require(ok,msg):
    if not ok: raise ValueError(msg)
def main():
    a=argparse.ArgumentParser(description=__doc__);a.add_argument('--positive-run',type=Path,required=True);a.add_argument('--baseline-build-receipt',type=Path,required=True);a.add_argument('--output',type=Path,required=True);args=a.parse_args()
    previous=args.positive_run.resolve();r=json.loads((previous/'receipt.json').read_text())
    require(r['status']=='fail' and r['failure']=='Old baseline did not discriminate','Unexpected preceding failure')
    positives=[x for x in r['cases'] if not x.get('expectedFailure')]
    require(len(positives)==12 and all(x['pass_'] for x in positives),'Missing positive case')
    for path,pin in r['inputs'].items(): require(sha(Path(path))==pin,'Frozen positive input changed')
    baseline=json.loads(args.baseline_build_receipt.read_text());out=args.output.resolve();require(not out.exists(),'New output required');out.mkdir(parents=True)
    receipt={'schema':1,'status':'running','createdUTC':datetime.datetime.now(datetime.timezone.utc).isoformat(),'positiveReceipt':str(previous/'receipt.json'),'positiveReceiptSHA256':sha(previous/'receipt.json'),'positiveCasesReused':12,'positiveCasesRepeated':0,'historicalInvalidControlPreserved':True,'cases':[],'builds':[],'staticChecks':[],'inputs':{},'noMRIAppsDevices':True}
    def save(): (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
    def freeze(source,destination,pin=None):
        raw=source.read_bytes();s=hashlib.sha256(raw).hexdigest();require(pin is None or pin==s,'Input mismatch '+str(source));destination.parent.mkdir(parents=True,exist_ok=True);destination.write_bytes(raw);destination.chmod(0o444);receipt['inputs'][str(destination)]={'sha256':s,'source':str(source)};return destination
    freeze(Path(__file__),out/'frozen/complete.py');freeze(args.baseline_build_receipt,out/'frozen/baseline-receipt.json')
    frozen=previous/'frozen';old=out/'old-frozen'
    for name in ['session-stdio.c','session-stdio.h','session-stdio-interpose.c']:
        require(baseline['inputSHA256'][name]!=sha(frozen/name),'Same baseline/candidate source '+name)
        freeze(args.baseline_build_receipt.parent/'inputs'/name,old/name,baseline['inputSHA256'][name])
    def call(argv,name):
        start=time.monotonic();p=subprocess.Popen(list(map(str,argv)),env={'PATH':'/usr/bin:/bin:/usr/sbin:/sbin'},stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,stderr=subprocess.PIPE,start_new_session=True);timed=False
        try: stdout,stderr=p.communicate(timeout=15)
        except subprocess.TimeoutExpired: timed=True;os.killpg(p.pid,signal.SIGKILL);stdout,stderr=p.communicate()
        x=out/(name+'.stdout.txt');y=out/(name+'.stderr.txt');x.write_bytes(stdout);y.write_bytes(stderr)
        return {'argv':list(map(str,argv)),'exitCode':p.returncode,'timedOut':timed,'seconds':round(time.monotonic()-start,3),'stdout':str(x),'stderr':str(y)}
    def build(argv,name):
        row=call(argv,name);receipt['builds'].append(row);save();require(row['exitCode']==0 and not row['timedOut'],'Build failed '+name)
    try:
        # Real positive binary observations, without loading or rebuilding it.
        for mode in ['plain','asan-ubsan']:
            image=previous/(mode+'-image.dylib');raw={}
            for flag in ['-imports','-exports']:
                row=call(['xcrun','dyld_info',flag,image],mode+flag);require(row['exitCode']==0,'dyld_info failed');raw[flag]=Path(row['stdout']).read_text()
            row=call(['xcrun','nm','-m',image],mode+'-symbols');require(row['exitCode']==0,'nm failed');symbols=Path(row['stdout']).read_text();checks={}
            for name in ['_select','_select$DARWIN_EXTSN','_pselect','_pselect$DARWIN_EXTSN']:
                pattern=r'(?<![A-Za-z0-9_$])'+re.escape(name)+r'(?=\s|$)'
                definitions=[x for x in symbols.splitlines() if re.search(pattern,x) and '(undefined)' not in x]
                checks[name]={'localDefined':bool(definitions) and all('non-external' in x for x in definitions),'imported':bool(re.search(pattern,raw['-imports'])),'exported':bool(re.search(pattern,raw['-exports']))}
            good=all(x['localDefined'] and not x['imported'] and not x['exported'] for x in checks.values());receipt['staticChecks'].append({'mode':mode,'image':str(image),'sha256':sha(image),'checks':checks,'pass':good});save();require(good,'Local symbol gate failed')
        image=out/'old-image.dylib';build(['xcrun','clang','-std=gnu11','-O1','-Wall','-Wextra','-Werror','-pthread','-dynamiclib','-fvisibility=hidden',old/'session-stdio-interpose.c',frozen/'caller.c','-o',image],'old-image-build')
        private=out/'child-negative';private.mkdir();row=call([previous/'plain-host',image,'dynamic-alias',private],'old-negative-dynamic-alias');text=Path(row['stdout']).read_text()
        row.update(case='old-v27-negative-dynamic-alias',expectedFailure=True,pass_=row['exitCode']==1 and not row['timedOut'] and 'DYNAMIC_ALIAS result=-1' in text and 'errno=45' in text);receipt['cases'].append(row);save();require(row['pass_'],'Historical negative failed to discriminate')
        for platform,sdk,target in [('mac','macosx','arm64-apple-macos14.0'),('device','iphoneos','arm64-apple-ios18.0'),('simulator','iphonesimulator','arm64-apple-ios18.0-simulator')]:
            row=call(['xcrun','--sdk',sdk,'--show-sdk-path'],'sdk-'+platform);require(row['exitCode']==0,'SDK failed');sdkpath=Path(row['stdout']).read_text().strip()
            for name in ['session-stdio.c','session-stdio-interpose.c']:
                obj=out/(platform+'-'+name+'.o');build(['xcrun','clang','-std=gnu11','-O2','-Wall','-Wextra','-Werror','-target',target,'-isysroot',sdkpath,'-c',frozen/name,'-o',obj],'compile-'+platform+'-'+name)
        receipt['status']='pass'
    except Exception as error: receipt['status']='fail';receipt['failure']=str(error)
    for path,x in receipt['inputs'].items(): x['afterSHA256']=sha(Path(path));x['unchanged']=x['afterSHA256']==x['sha256']
    receipt['positiveInputsStillUnchanged']=all(sha(Path(p))==pin for p,pin in r['inputs'].items());receipt['allInputsUnchanged']=all(x['unchanged'] for x in receipt['inputs'].values()) and receipt['positiveInputsStillUnchanged'];save()
    return 0 if receipt['status']=='pass' and receipt['allInputsUnchanged'] else 1
if __name__=='__main__':raise SystemExit(main())
