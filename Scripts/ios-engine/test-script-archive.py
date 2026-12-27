#!/usr/bin/env python3
"""Actual protected script archive header, technical MRI and real streaming zlib."""
import argparse,hashlib,json,os,shutil,subprocess,time
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2];FIX=ROOT/'Tests/Fixtures/NativeScriptArchive'
ENGINES=['mkxp-z-apple-mobile','mkxp-z']
CASES=['validate-root','validate-row','validate-short','validate-name','validate-compressed','validate-nul',
       'decode-empty','decode-4095','decode-4096','decode-4097','decode-8191','decode-8192','decode-8193',
       'decode-utf8','decode-binary','decode-truncated','decode-corrupt','decode-no-input',
       'publish','frozen','empty-archive','string-first','string-second','array-first','array-second','store-second',
       'late-decode','trace-raise','gc-stress','finalizers','count-mismatch','runtime-name','runtime-source','runtime-row',
       'caller-plain','caller-binary','caller-explicit','caller-late-decode','caller-native-std','caller-native-unknown']
SUPPLEMENT=['consume-success','consume-second-failure','consume-store-failure','consume-trace-failure']
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def main():
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('--workdir',type=Path,required=True)
    parser.add_argument('--cases',nargs='+',choices=CASES+SUPPLEMENT);parser.add_argument('--ruby',type=Path,default=Path('/opt/homebrew/opt/ruby/bin/ruby'));a=parser.parse_args();out=a.workdir.resolve()
    if out.exists():raise ValueError('Fresh output required')
    out.mkdir(parents=True);sources=[Path(__file__).resolve(),*FIX.glob('*')]+[ROOT/'ThirdParty'/e/p for e in ENGINES for p in ['binding/script-archive.h','binding/binding-mri.cpp','src/util/exception.h']]
    pins={str(p):sha(p) for p in sources}
    for p in sources:
        d=out/'frozen'/p.relative_to(ROOT);d.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(p,d)
    if sha(ROOT/'ThirdParty'/ENGINES[0]/'binding/script-archive.h')!=sha(ROOT/'ThirdParty'/ENGINES[1]/'binding/script-archive.h'):raise ValueError('Expected identical common headers')
    receipt={'status':'running','cases':a.cases or CASES,'sourcePins':pins,'results':[],'limits':[
        'Actual common header included unchanged; Exception header real; local Homebrew MRI3.4 and system zlib real.',
        'Ruby constructor/array-dup/array-store failure seams raise immediately before real Ruby API; no native throw in Ruby callbacks.',
        'Caller preparation/try-catch block extracted unchanged for each engine; filesystem/preloads/eval not extracted.',
        'Native normalizer and Debug dependency seams; profile absent and legacy normalizers no-op. No certified SHA positive coverage.',
        'Caller native normalizer seams throw only during native preparation outside rb_protect, testing actual catch/error conversion.',
        'NativeOwner std::string scope measures C++ unwinding; actual Source vector/string lifetime follows RAII outside protect.',
        'GC.stress/finalizers exercised without asserting arbitrary allocation failure or fully reclaiming Ruby heap.',
        'ASan/UBSan covers fixture/header C++, not linked MRI. LeakSanitizer disabled; child15s. No apps/games/VM18/19/31/sim/devices.'
    ]}
    def save():(out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
    save()
    def run(cmd,log,expect=None,env=None):
        start=time.monotonic()
        try:p=subprocess.run(cmd,capture_output=True,text=True,timeout=15,env=env);body=p.stdout+p.stderr;code=p.returncode
        except subprocess.TimeoutExpired as error:body=str(error);code='timeout'
        log.write_text(body);good=code==0 and(expect is None or expect in body)
        receipt['results'].append({'name':str(log.relative_to(out)),'command':cmd,'exit':code,'pass':good,'seconds':time.monotonic()-start,'logSHA256':sha(log)});save()
        if not good:raise RuntimeError('Failed '+str(log))
        return body
    try:
        info=run([str(a.ruby),'-rrbconfig','-rjson','-e','puts JSON.generate(RbConfig::CONFIG.slice("rubyhdrdir","rubyarchhdrdir","libdir","LIBRUBYARG_SHARED","RUBY_PROGRAM_VERSION"))'],out/'ruby-info.log')
        config=json.loads(info);receipt['rubyConfig']=config;receipt['rubyExecutableSHA256']=sha(a.ruby.resolve())
        for engine in ENGINES:
            er=out/'frozen/ThirdParty'/engine;source=(er/'binding/binding-mri.cpp').read_text();begin=source.index('    if (RPGMRScriptArchive::validate(scriptArray))',source.index('static void runRMXPScripts('));end=source.index('    mkxp::ScriptBootstrap::loadEnginePreloads();',begin) if engine==ENGINES[0] else source.index('    /* Execute preloaded scripts */',begin)
            caller=source[begin:end]
            for mode,flags in [('plain',[]),('asan-ubsan',['-fsanitize=address,undefined'])]:
                d=out/engine/mode;d.mkdir(parents=True);p=d/'caller.inc';p.write_text(caller);receipt.setdefault('generatedPins',{})[str(p)]=sha(p)
                binary=d/'host';fixture=out/'frozen'/FIX.relative_to(ROOT)
                cmd=['xcrun','clang++','-std=c++17','-O1','-g','-Wall','-Wextra','-Werror','-Wno-unused-function','-fno-omit-frame-pointer',*flags,'-DFIXTURE_MOBILE='+('1' if engine==ENGINES[0] else '0'),'-I'+str(d),'-I'+str(er/'binding'),'-I'+str(er/'src/util'),'-isystem',config['rubyhdrdir'],'-isystem',config['rubyarchhdrdir'],str(fixture/'host.cpp'),'-L'+config['libdir'],config['LIBRUBYARG_SHARED'],'-Wl,-rpath,'+config['libdir'],'-lz','-o',str(binary)]
                run(cmd,d/'compile.log');receipt.setdefault('binaryPins',{})[str(binary)]=sha(binary)
                env=dict(os.environ,ASAN_OPTIONS='detect_leaks=0:abort_on_error=1',UBSAN_OPTIONS='halt_on_error=1');env.pop('MKXPZ_CERTIFIED_RUNTIME_PROFILE',None)
                for case in a.cases or CASES:run([str(binary),case,str(fixture/'setup.rb')],d/(case+'.log'),'PASS '+case,env)
        receipt['status']='pass'
    except Exception as error:receipt['status']='failed';receipt['error']=str(error)
    finally:receipt['sourcePinsAfter']={str(p):sha(p) for p in sources};receipt['inputsUnchanged']=pins==receipt['sourcePinsAfter'];save()
    if receipt['status']!='pass':raise SystemExit(receipt.get('error','failed'))
    print(json.dumps({'status':'pass','commands':len(receipt['results']),'receipt':str(out/'receipt.json'),'inputsUnchanged':receipt['inputsUnchanged']}))
if __name__=='__main__':main()
