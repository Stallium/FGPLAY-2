#!/usr/bin/env python3
"""Extract real iOS error routing bodies and test them in isolated macOS children."""
import argparse,datetime,hashlib,json,pathlib,re,shutil,subprocess,sys
ROOT=pathlib.Path(__file__).resolve().parents[2]
p=argparse.ArgumentParser(description=__doc__);p.add_argument('--source',type=pathlib.Path,default=ROOT/'ThirdParty/mkxp-z-apple-mobile/src/app_bridge.cpp');p.add_argument('--output',type=pathlib.Path,required=True);p.add_argument('--expect-old-replay',action='store_true');a=p.parse_args()
if a.output.exists():p.error('Output must be new')
a.output.mkdir(parents=True);source=a.source.resolve();data=source.read_bytes();(a.output/'app_bridge.cpp').write_bytes(data);text=data.decode()
# Mask strings/comments for bracket scanning while preserving source offsets.
masked=re.sub(r'//[^\n]*|/\*[\s\S]*?\*/|"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'',lambda m:' '*len(m.group()),text)
names=['waitForDismissal','mkxp_setErrorMessage','mkxp_presentErrorAndWait','mkxp_signalErrorDismissed','mkxp_setErrorMessageCallback'];parts=[];spans=[]
for name in names:
 start=text.index('void '+name+'(');brace=masked.index('{',start);depth=1;end=brace+1
 while depth:
  if masked[end]=='{':depth+=1
  elif masked[end]=='}':depth-=1
  end+=1
 parts.append(text[start:end]);spans.append({'function':name,'startLine':text[:start].count('\n')+1,'endLine':text[:end].count('\n')+1})
(a.output/'extracted.h').write_text('\n\n'.join(parts)+'\n');host=ROOT/'Tests/Fixtures/NativeErrorDialog/host.cpp';shutil.copy2(host,a.output/'host.cpp');shutil.copy2(__file__,a.output/'runner.py')
rows=[]
for mode,flags in [('plain',[]),('asan-ubsan',['-fsanitize=address,undefined','-fno-omit-frame-pointer']),('tsan',['-fsanitize=thread'])]:
 exe=a.output/('host-'+mode);cmd=['xcrun','clang++','-std=c++17','-O1','-g','-Wall','-Wextra','-Werror','-pthread','-framework','CoreFoundation',*flags,str(a.output/'host.cpp'),'-o',str(exe)];compile=subprocess.run(cmd,capture_output=True,text=True);(a.output/(mode+'-compile.log')).write_text(compile.stdout+compile.stderr)
 if compile.returncode:rows.append({'mode':mode,'compileExit':compile.returncode,'command':cmd,'pass':False});continue
 for case in ['replay','early','worker','main']:
  expected=1 if a.expect_old_replay and case=='replay'else 0
  try:
   run=subprocess.run([str(exe.resolve()),case],capture_output=True,text=True,timeout=10);log=run.stdout+run.stderr;exit=run.returncode;timeout=False
  except subprocess.TimeoutExpired as e:
   log=str(e.stdout)+str(e.stderr);exit=None;timeout=True
  (a.output/(mode+'-'+case+'.log')).write_text(log);rows.append({'mode':mode,'case':case,'exit':exit,'expectedExit':expected,'timeout':timeout,'pass':not timeout and exit==expected,'command':[str(exe.resolve()),case]})
receipt={'timeUTC':datetime.datetime.now(datetime.timezone.utc).isoformat(),'status':'pass'if all(x['pass']for x in rows)else'failed','negativeControl':a.expect_old_replay,'source':str(source),'sourceSHA256':hashlib.sha256(data).hexdigest(),'sourceUnchanged':source.read_bytes()==data,'functionSpans':spans,'results':rows,'pins':{f.name:hashlib.sha256(f.read_bytes()).hexdigest()for f in a.output.iterdir()if f.is_file()},'limits':['Only the real iOS error routing function bodies; globals and callback fire/set are explicit thread-safe stubs','No UIKit/Swift lifecycle, VM, app, simulator, device or full engine','TSan covers this harness, not callback retirement/context lifetime of production ScopedCallback','No new resetSessionState full-body test; new pending clear there is inspection/build evidence separately']};(a.output/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n');print(json.dumps({'status':receipt['status'],'sourceSHA256':receipt['sourceSHA256'],'results':rows},indent=2));sys.exit(0 if receipt['status']=='pass'else 1)
