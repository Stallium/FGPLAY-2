#!/usr/bin/env python3
"""Directed actual-source raiseRbExc probes with real technical MRI, not the engine."""
import argparse,hashlib,json,os,re,shutil,subprocess,time
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
FIX=ROOT/'Tests/Fixtures/NativeExceptionTranslation'
ENGINES=['mkxp-z-apple-mobile','mkxp-z']
CASES=['mapping-'+str(i) for i in range(11)]+['utf8','empty','long','nul','message-raise','gc','initializer-raise','initializer-gc','class-allocation-raise']
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def function(text,name):
    match=re.search(r'^(?:static VALUE|void) '+name+r'\(',text,re.M)
    if not match:raise ValueError('Missing actual function '+name)
    opening=text.index('{',match.start());depth=0
    token=re.compile(r'//[^\n]*|/\*[\s\S]*?\*/|"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'|[{}]')
    for part in token.finditer(text,opening):
        if part.group()=='{':depth+=1
        elif part.group()=='}':
            depth-=1
            if depth==0:return text[match.start():part.end()]
    raise ValueError('Unclosed '+name)
def main():
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('--workdir',type=Path,required=True)
    parser.add_argument('--ruby',type=Path,default=Path('/opt/homebrew/opt/ruby/bin/ruby'));args=parser.parse_args()
    out=args.workdir.resolve()
    if out.exists():raise ValueError('New evidence output required')
    out.mkdir(parents=True)
    beforeRoot=ROOT/'output/bloque2-resume-2026-10-03/exception-translation-root/before'
    sources=[Path(__file__).resolve(),*FIX.glob('*')]
    for engine in ENGINES:
        sources.extend([ROOT/'ThirdParty'/engine/'binding/binding-util.cpp',ROOT/'ThirdParty'/engine/'binding/binding-util.h',ROOT/'ThirdParty'/engine/'src/util/exception.h',beforeRoot/engine/'binding-util.cpp'])
    pins={str(p):sha(p) for p in sources}
    for p in sources:
        dest=out/'frozen'/p.relative_to(ROOT);dest.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(p,dest)
    receipt={'status':'running','sourcePins':pins,'results':[],'limits':[
        'MRI Homebrew 3.4 real, legacy MRI18/19/31 ABIs not executed.',
        'Actual Exception header, enum, mapping and helper function bodies extracted unchanged; RbData only class VALUE array seam.',
        'String seam raises a Ruby sentinel immediately before real rb_str_new2; no C++ throw crosses MRI.',
        'Global new/delete replacement uses malloc/free and counts only the target Exception pointer; destructor/source header unchanged.',
        'Old failure intentionally retains one target until its isolated child exits; LeakSanitizer disabled; no forced free to make negative PASS.',
        'ASan/UBSan covers fixture/helper C++, not Homebrew MRI; no game/engine/app/device. Child timeout 15s.'
    ]}
    def save():(out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
    def run(cmd,log,required=None,env=None):
        t=time.monotonic()
        try:
            p=subprocess.run(cmd,capture_output=True,text=True,timeout=15,env=env);data=p.stdout+p.stderr;code=p.returncode
        except subprocess.TimeoutExpired as error:data=str(error);code='timeout'
        log.write_text(data);okay=code==0 and(required is None or required in data)
        receipt['results'].append({'name':str(log.relative_to(out)),'command':cmd,'exit':code,'pass':okay,'seconds':time.monotonic()-t,'logSHA256':sha(log)})
        save()
        if not okay:raise RuntimeError('Failed '+str(log))
        return data
    save()
    try:
        info=run([str(args.ruby),'-rrbconfig','-rjson','-e','puts JSON.generate(RbConfig::CONFIG.slice("rubyhdrdir","rubyarchhdrdir","libdir","LIBRUBYARG_SHARED","RUBY_PROGRAM_VERSION"))'],out/'ruby-info.log')
        config=json.loads(info);receipt['rubyConfig']=config;receipt['rubyExecutableSHA256']=sha(args.ruby.resolve())
        for engine in ENGINES:
            engineRoot=out/'frozen/ThirdParty'/engine
            header=(engineRoot/'binding/binding-util.h').read_text()
            enum=re.search(r'enum RbException\s*\{[\s\S]*?\};',header).group()
            for mode in ['plain','asan-ubsan','old-negative']:
                directory=out/engine/mode;directory.mkdir(parents=True)
                source=(out/'frozen'/beforeRoot.relative_to(ROOT)/engine/'binding-util.cpp' if mode=='old-negative' else engineRoot/'binding/binding-util.cpp').read_text()
                mapping=re.search(r'const RbException excToRbExc\[\]\s*=\s*\{[\s\S]*?\};',source).group()
                payload=mapping+'\n'+('\n'.join(function(source,n) for n in ['nativeExceptionMessage','releaseNativeException'])+'\n' if mode!='old-negative' else '')+function(source,'raiseRbExc')+'\n'
                (directory/'translation.inc').write_text(payload);(directory/'rb-exception-enum.inc').write_text(enum+'\n')
                receipt.setdefault('generatedPins',{}).update({str(p):sha(p) for p in [directory/'translation.inc',directory/'rb-exception-enum.inc']})
                binary=directory/'host';san=['-fsanitize=address,undefined'] if mode=='asan-ubsan' else []
                cmd=['xcrun','clang++','-std=c++17','-O1','-g','-Wall','-Wextra','-Werror','-fno-omit-frame-pointer',*san,'-I'+str(directory),'-I'+str(engineRoot/'src/util'),'-isystem',config['rubyhdrdir'],'-isystem',config['rubyarchhdrdir'],str(out/'frozen'/FIX.relative_to(ROOT)/'host.cpp'),'-L'+config['libdir'],config['LIBRUBYARG_SHARED'],'-Wl,-rpath,'+config['libdir'],'-o',str(binary)]
                run(cmd,directory/'compile.log');receipt.setdefault('binaryPins',{})[str(binary)]=sha(binary)
                env=dict(os.environ,ASAN_OPTIONS='detect_leaks=0:abort_on_error=1',UBSAN_OPTIONS='halt_on_error=1')
                for case in (['old-message-raise'] if mode=='old-negative' else CASES):run([str(binary),case],directory/(case+'.log'),'EXPECTED_NEGATIVE' if mode=='old-negative' else 'PASS '+case,env)
        receipt['status']='pass'
    except Exception as error:receipt['status']='failed';receipt['error']=str(error)
    finally:
        receipt['sourcePinsAfter']={str(p):sha(p) for p in sources};receipt['inputsUnchanged']=pins==receipt['sourcePinsAfter'];save()
    if receipt['status']!='pass':raise SystemExit(receipt.get('error','failed'))
    print(json.dumps({'status':receipt['status'],'commands':len(receipt['results']),'receipt':str(out/'receipt.json'),'inputsUnchanged':receipt['inputsUnchanged']}))
if __name__=='__main__':main()
