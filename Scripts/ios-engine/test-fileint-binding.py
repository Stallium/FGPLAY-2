#!/usr/bin/env python3
"""Actual FileInt bodies, local technical MRI and explicit in-memory PHYSFS dependency seams."""
import argparse,hashlib,json,os,re,shutil,subprocess,time
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2];FIX=ROOT/'Tests/Fixtures/NativeFileInt'
ENGINES=['mkxp-z-apple-mobile','mkxp-z']
CASES=['raw','raw-native-error','raw-empty','marshal','marshal-raise','marshal-invalid','close-hostile','string-raise',
       'wrapper-singleton-hostile','wrapper-allocation-fail','rw-allocation-fail','archive-success','archive-ruby-error',
       'archive-native-engine','archive-native-std','archive-native-unknown',
       'read-partial','read-all-partial','read-zero','read-empty','read-eof','read-negative','read-huge',
       'read-tell-fail','read-fallback','read-size-fail','read-restore-fail','read-end-before-cur','read-remaining',
       'read-invalid-count','read-native-error','read-closed','close-twice']
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def function(text,pattern):
    match=re.search(pattern,text,re.M)
    if not match:raise ValueError('Missing real source '+pattern)
    opening=text.index('{',match.start());depth=0
    token=re.compile(r'//[^\n]*|/\*[\s\S]*?\*/|"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'|[{}]')
    for part in token.finditer(text,opening):
        if part.group()=='{':depth+=1
        elif part.group()=='}':
            depth-=1
            if depth==0:return text[match.start():part.end()]
    raise ValueError('Unclosed function '+pattern)
def main():
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('--workdir',type=Path,required=True)
    parser.add_argument('--ruby',type=Path,default=Path('/opt/homebrew/opt/ruby/bin/ruby'));args=parser.parse_args();out=args.workdir.resolve()
    if out.exists():raise ValueError('New workdir required')
    out.mkdir(parents=True)
    sources=[Path(__file__).resolve(),*FIX.glob('*')]+[ROOT/'ThirdParty'/e/f for e in ENGINES for f in
        ['binding/filesystem-binding.cpp','binding/binding-mri.cpp','binding/binding-util.h','src/filesystem/filesystem.cpp','src/util/exception.h']]
    before={str(p):sha(p) for p in sources}
    for p in sources:
        d=out/'frozen'/p.relative_to(ROOT);d.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(p,d)
    receipt={'status':'running','sourcePins':before,'results':[],'limits':[
        'MRI Homebrew3.4 technical host, no MRI18/19/31 ABIs or full engine.',
        'Actual FileInt factory/read/close/load functions and archive-protect helper; real typed wrapper private-data helpers.',
        'SDL struct, bounded SDL_strlcpy, error TLS and in-memory PHYSFS backend/openReadRaw/SharedState/optional integer parse are explicit dependency seams.',
        'Real SDL-to-PHYSFS callbacks incl close and read extracted unchanged; PHYSFS failures/sizes synthetic.',
        'Native loaders tested for immediate handle close; GC/cleanup need not reclaim every conservatively rooted Ruby wrapper.',
        'Direct test port retired explicitly via real setPrivateData(NULL), not a claim that Ruby cleanup frees all wrappers.',
        'Modern noGVL observed inside actual callback, no concurrent same-port close tested/resolved.',
        'ASan/UBSan instruments fixture/helper, not linked MRI; LeakSanitizer disabled; child timeout15s; no apps/games/devices.'
    ]}
    def save():(out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
    def run(cmd,log,required=None,env=None):
        t=time.monotonic()
        try:p=subprocess.run(cmd,capture_output=True,text=True,timeout=15,env=env);data=p.stdout+p.stderr;code=p.returncode
        except subprocess.TimeoutExpired as error:data=str(error);code='timeout'
        log.write_text(data);okay=code==0 and(required is None or required in data)
        receipt['results'].append({'name':str(log.relative_to(out)),'command':cmd,'exit':code,'pass':okay,'seconds':time.monotonic()-t,'logSHA256':sha(log)});save()
        if not okay:raise RuntimeError('Failed '+str(log))
        return data
    save()
    try:
        config=json.loads(run([str(args.ruby),'-rrbconfig','-rjson','-e','puts JSON.generate(RbConfig::CONFIG.slice("rubyhdrdir","rubyarchhdrdir","libdir","LIBRUBYARG_SHARED","RUBY_PROGRAM_VERSION"))'],out/'ruby-info.log'))
        receipt['rubyConfig']=config;receipt['rubyExecutableSHA256']=sha(args.ruby.resolve())
        for engine in ENGINES:
            er=out/'frozen/ThirdParty'/engine;fs=(er/'binding/filesystem-binding.cpp').read_text();util=(er/'binding/binding-util.h').read_text();rw=(er/'src/filesystem/filesystem.cpp').read_text();mri=(er/'binding/binding-mri.cpp').read_text()
            payload=fs[fs.index('static void fileIntFreeInstance('):fs.index('RB_METHOD_GUARD(kernelLoadData)')]
            private=function(util,r'^template <class C> inline C \*getPrivateDataNoRaise\(')+'\n'+function(util,r'^template <class C> inline C \*getPrivateData\(')+'\n'+function(util,r'^static inline void setPrivateData\(')+'\n'+function(util,r'^template <rb_data_type_t \*rbType> static VALUE classAllocate\(')
            rwops='\n'.join(function(rw,r'^static [^\n]*\b'+name+r'\(') for name in ['sdlPHYS','SDL_RWopsSize','SDL_RWopsSeek','SDL_RWopsRead','SDL_RWopsWrite','SDL_RWopsClose','SDL_RWopsCloseFree','initReadOps'])
            archive=mri[mri.index('struct ScriptArchiveLoad {'):mri.index('struct BacktraceData {')]
            register=fs[fs.index('void fileIntBindingInit() {'):fs.index('_rb_define_method(klass, "close", fileIntClose);')+len('_rb_define_method(klass, "close", fileIntClose);')]+'\n}\n'
            for mode,flags in [('plain',[]),('asan-ubsan',['-fsanitize=address,undefined'])]:
                d=out/engine/mode;d.mkdir(parents=True)
                for name,text in [('fileint.inc',payload),('private-data.inc',private),('rwops.inc',rwops),('archive.inc',archive),('register.inc',register)]:
                    p=d/name;p.write_text(text+'\n');receipt.setdefault('generatedPins',{})[str(p)]=sha(p)
                binary=d/'host';cmd=['xcrun','clang++','-std=c++17','-O1','-g','-Wall','-Wextra','-Werror','-Wno-unused-parameter','-Wno-unused-function','-Wno-missing-braces','-fno-omit-frame-pointer',*flags,'-I'+str(d),'-I'+str(er/'src/util'),'-isystem',config['rubyhdrdir'],'-isystem',config['rubyarchhdrdir'],str(out/'frozen'/FIX.relative_to(ROOT)/'host.cpp'),'-L'+config['libdir'],config['LIBRUBYARG_SHARED'],'-Wl,-rpath,'+config['libdir'],'-o',str(binary)]
                run(cmd,d/'compile.log');receipt.setdefault('binaryPins',{})[str(binary)]=sha(binary)
                env=dict(os.environ,ASAN_OPTIONS='detect_leaks=0:abort_on_error=1',UBSAN_OPTIONS='halt_on_error=1')
                for case in CASES:run([str(binary),case],d/(case+'.log'),'PASS '+case,env)
        receipt['status']='pass'
    except Exception as error:receipt['status']='failed';receipt['error']=str(error)
    finally:receipt['sourcePinsAfter']={str(p):sha(p) for p in sources};receipt['inputsUnchanged']=receipt['sourcePinsAfter']==before;save()
    if receipt['status']!='pass':raise SystemExit(receipt.get('error','failed'))
    print(json.dumps({'status':'pass','commands':len(receipt['results']),'receipt':str(out/'receipt.json'),'inputsUnchanged':receipt['inputsUnchanged']}))
if __name__=='__main__':main()
