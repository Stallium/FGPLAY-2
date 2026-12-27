#!/usr/bin/env python3
"""Validate real immutable filename index against prior ordered strncmp semantics.
Local C++ fixture only. No game, app, simulator or device operations.
"""
import argparse,datetime,hashlib,json,pathlib,shutil,subprocess,sys
ROOT=pathlib.Path(__file__).resolve().parents[2]
p=argparse.ArgumentParser(description=__doc__)
p.add_argument('--source',type=pathlib.Path,default=ROOT/'ThirdParty/mkxp-z-apple-mobile/src/filesystem/filename_index.h')
p.add_argument('--output',type=pathlib.Path,required=True)
p.add_argument('--benchmark',action='store_true',help='Optional isolated 20,000-name lookup benchmark; avoid concurrent measurements.')
a=p.parse_args();source=a.source.resolve();out=a.output.resolve()
if out.exists():p.error('Output must be new; retain earlier attempts.')
out.mkdir(parents=True);original=source.read_bytes();(out/'filename_index.h').write_bytes(original)
shutil.copy2(ROOT/'Tests/Fixtures/NativeFilenameIndex/host.cpp',out/'host.cpp');shutil.copy2(__file__,out/'runner.py')
rows=[]
for mode,flags in [('plain',['-O2']),('asan-ubsan',['-O1','-g','-fsanitize=address,undefined','-fno-omit-frame-pointer'])]:
 exe=out/('host-'+mode);cmd=['xcrun','clang++','-std=c++17','-Wall','-Wextra','-Werror','-pedantic',*flags,'-I',str(out),str(out/'host.cpp'),'-o',str(exe)]
 compiled=subprocess.run(cmd,capture_output=True,text=True,timeout=60);(out/(mode+'-compile.log')).write_text(compiled.stdout+compiled.stderr);row={'mode':mode,'compileCommand':cmd,'compileExit':compiled.returncode,'pass':False};rows.append(row)
 if compiled.returncode:continue
 argv=[str(exe)]+(['--benchmark']if mode=='plain'and a.benchmark else[]);run=subprocess.run(argv,capture_output=True,text=True,timeout=45);(out/(mode+'-run.log')).write_text(run.stdout+run.stderr);row.update(runCommand=argv,runExit=run.returncode)
 try:row['result']=json.loads(run.stdout);row['pass']=run.returncode==0 and row['result']['status']=='PASS'and row['result']['candidateComparisons']>25000 and row['result']['handlerOutcomeChecks']>175000 and not run.stderr
 except (json.JSONDecodeError,KeyError):row['pass']=False
unchanged=source.read_bytes()==original;receipt={'status':'PASS'if unchanged and all(r['pass']for r in rows)else'FAILED','verifiedUTC':datetime.datetime.now(datetime.timezone.utc).isoformat(),'source':str(source),'sourceSHA256':hashlib.sha256(original).hexdigest(),'sourceUnchanged':unchanged,'results':rows,'pins':{f.name:hashlib.sha256(f.read_bytes()).hexdigest()for f in out.iterdir()if f.is_file()},'limits':['Filename selection only, using real frozen header. Handler success/failure/fallback is a model of the unchanged production callback.','Pre-normalized lowercase/NFC names; no Unicode normalization tests. Embedded NUL paths are outside the C-string filename contract.','Optional benchmark measures local in-memory names, not IO/decoding or gameplay FPS.','No app/device/library modifications.']};(out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n');print(json.dumps({'status':receipt['status'],'sourceUnchanged':unchanged,'results':rows},indent=2));sys.exit(0 if receipt['status']=='PASS'else 1)
