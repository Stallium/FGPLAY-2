#!/usr/bin/env python3
"""Real rapidcsv before/current headers from both engines; small byte-exact regression."""
import argparse,hashlib,json,shutil,subprocess
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
FIXTURE=ROOT/'Tests/Fixtures/NativeCSV/rapidcsv.cpp'
OLD=ROOT/'output/bloque2-resume-2026-10-03/private-binding-integration/rapidcsv-before'
NAMES=['no-bom','utf8-bom','zero-bytes','one-byte','two-bytes','partial-bom-one','partial-bom-two','bom-only']
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def main():
 ap=argparse.ArgumentParser(description=__doc__);ap.add_argument('--output',type=Path,required=True);a=ap.parse_args();out=a.output.resolve()
 if out.exists():ap.error('Unique output required')
 out.mkdir(parents=True);headers={engine+'-'+era:(ROOT/'ThirdParty'/engine/'src/util/rapidcsv.h' if era=='current' else OLD/(engine+'.h'))for engine in ['mkxp-z-apple-mobile','mkxp-z']for era in ['before','current']};paths=list(headers.values())+[FIXTURE,Path(__file__).resolve()];pins={str(p):sha(p)for p in paths};frozen=out/'frozen';frozen.mkdir()
 for i,p in enumerate(paths):shutil.copy2(p,frozen/(str(i)+'-'+p.name))
 records=[];failure=None;oracle=None
 def call(command,name,env=None):
  environment={'PATH':'/usr/bin:/bin:/usr/sbin:/sbin'};environment.update(env or {})
  try:p=subprocess.run(list(map(str,command)),capture_output=True,timeout=20,env=environment);stdout=p.stdout;stderr=p.stderr;code=p.returncode;timed=False
  except subprocess.TimeoutExpired as e:stdout=e.stdout or b'';stderr=e.stderr or b'';code=None;timed=True
  op=out/(name+'.stdout.txt');ep=out/(name+'.stderr.txt');op.write_bytes(stdout);ep.write_bytes(stderr);return{'command':list(map(str,command)),'exit':code,'timeout':timed,'stdout':str(op),'stderr':str(ep)}
 try:
  for name,header in headers.items():
   folder=out/name;folder.mkdir();shutil.copy2(header,folder/'rapidcsv.h');shutil.copy2(FIXTURE,folder/'fixture.cpp')
   current=name.endswith('current');content=header.read_text();assert ('static constexpr std::array<char, 3> s_Utf8BOM' in content) if current else ('static const std::vector<char> s_Utf8BOM' in content)
   for mode,flags,env in [('plain',[],{}),('asan-ubsan',['-fsanitize=address,undefined','-fno-sanitize-recover=all'],{'ASAN_OPTIONS':'detect_leaks=0:halt_on_error=1','UBSAN_OPTIONS':'halt_on_error=1'})]:
    label=name+'-'+mode;binary=folder/('csv-'+mode);r=call(['xcrun','clang++','-std=c++14','-O1','-g','-Wall','-Wextra','-Werror','-fno-omit-frame-pointer',folder/'fixture.cpp','-o',binary]+flags,'build-'+label);r.update(kind='build',pass_=r['exit']==0 and not r['timeout']);r['pass']=r.pop('pass_');records.append(r)
    if not r['pass']:raise RuntimeError('Build failed '+label)
    work=folder/mode;work.mkdir();r=call([binary,work],label,env);r.update(kind='regression',header=name,mode=mode,pass_=r['exit']==0 and not r['timeout'] and Path(r['stdout']).read_text()==''.join('PASS '+c+'\n'for c in NAMES));r['pass']=r.pop('pass_');records.append(r);print(label,str(r['pass']),flush=True)
    if not r['pass']:raise RuntimeError('First case failure '+label)
    outputs={p.name:sha(p)for p in work.glob('*.csv')};r['outputSHA256']=outputs;r['binarySHA256']=sha(binary)
    if oracle is None:oracle=outputs
    r['byteIdenticalToFirstBeforeControl']=outputs==oracle
    if not r['byteIdenticalToFirstBeforeControl']:raise RuntimeError('Before/current byte parity failed')
 except Exception as e:failure=repr(e)
 unchanged={p:{'before':h,'after':sha(Path(p)),'unchanged':h==sha(Path(p))}for p,h in pins.items()};passed=not failure and all(x['pass']for x in records) and sum(x['kind']=='regression'for x in records)==8 and all(x['unchanged']for x in unchanged.values())
 (out/'receipt.json').write_text(json.dumps({'status':'pass'if passed else'fail','failure':failure,'inputs':unchanged,'records':records,'cases':NAMES,'scope':__doc__,'limits':['Whole header real; ordinary disposable Mac process with owned fixture CSVs','File Save preserves BOM, ostream Save deliberately omits it: original and current agree','No MRI/binding/dylib-unload/app/game/device/sim/CSV numeric conversion claim','Only functionality regression; zero-constructor final binding gate remains root build40 evidence','LeakSanitizer disabled; ASan/UBSan enabled; no product edit']},indent=2)+'\n');print(out/'receipt.json');return 0 if passed else 1
if __name__=='__main__':raise SystemExit(main())
