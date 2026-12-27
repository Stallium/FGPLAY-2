#!/usr/bin/env python3
"""Real MRI technical probes for the actual protected script-evaluation header."""
import argparse
import hashlib
import json
import os
import re
from pathlib import Path
import shutil
import subprocess
import time

ROOT=Path(__file__).resolve().parents[2]
FIX=ROOT/'Tests/Fixtures/NativeScriptEvaluation'
ENGINES=['mkxp-z-apple-mobile','mkxp-z']
CASES=['utf8','raw','empty','values','named','null-state-success','null-state-error',
       'large-source','large-filename','large-named','missing','syntax','runtime',
       'string-first','string-second','formatter-hostile','formatter-nil','formatter-frozen']
BOOTSTRAP_CASES=['bundled-'+policy+'-'+mode for policy in ['required','optional'] for mode in
                 ['success','runtime','syntax','hostile','empty','missing']]
BOOTSTRAP_CASES += ['config-missing','config-empty','config-runtime','config-syntax','config-pre-post-distinct',
                    'config-pre-firstfail','config-post-firstfail','config-terminated',
                    'required-list']
BOOTSTRAP_CASES += ['wrapper-named-success','wrapper-source-success','wrapper-named-error','wrapper-source-error','wrapper-source-raw',
                    'optional-load-allowlist','optional-syntax-boundary','optional-type-boundary','optional-null',
                    'optional-formatter-raise','optional-formatter-nil','optional-formatter-type','optional-formatter-hostile',
                    'optional-formatter-frozen','optional-formatter-nul']
MAC_CASES=['custom-missing','custom-empty','custom-runtime','custom-syntax','custom-hostile',
           'postload-once','postload-firstfail','postload-cancel-before','postload-cancel-between',
           'breadcrumb-failure','breadcrumb-hostile','rgss-main-error','rgss-main-cancel','rgss-main-success',
           'show-hostile','show-frozen']

def sha(path):return hashlib.sha256(path.read_bytes()).hexdigest()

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
    raise ValueError('Unclosed real source function')

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--workdir',type=Path,required=True)
    parser.add_argument('--ruby',type=Path,default=Path('/opt/homebrew/opt/ruby/bin/ruby'))
    parser.add_argument('--bootstrap',action='store_true',help='Second cohort: real mobile bootstrap namespace + explicit FS/config dependencies')
    parser.add_argument('--mac-callers',action='store_true',help='Directed Mac binding helpers; explicit config/telemetry dependency seams')
    args=parser.parse_args();out=args.workdir.resolve()
    if args.bootstrap and args.mac_callers:raise ValueError('Choose a single cohort')
    if out.exists():raise ValueError('New output directory required')
    out.mkdir(parents=True)
    sources=[Path(__file__).resolve()]+list(FIX.glob('*'))
    sources += [ROOT/'ThirdParty'/engine/'binding'/name for engine in ENGINES for name in
                ['script-evaluation.h','exception-report.h']]
    if args.bootstrap:
        sources += [ROOT/'ThirdParty/mkxp-z-apple-mobile/binding'/name for name in ['script-bootstrap.cpp','script-bootstrap.h','binding-mri.cpp']]
    if args.mac_callers:sources.append(ROOT/'ThirdParty/mkxp-z/binding/binding-mri.cpp')
    before={str(p):sha(p) for p in sources}
    frozen=out/'frozen'
    for p in sources:
        dest=frozen/p.relative_to(ROOT);dest.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(p,dest)
    receipt={'status':'running','sourcePins':before,'results':[],
             'limits':['MRI Homebrew3.4 real; no MRI18/19/31 binary ABI validation.',
                       ('Mac helper bodies extracted unchanged; rgss_main guard macro becomes a synthetic VALUE self signature, RB_UNUSED_PARAM maps to self. Native guard exception translation and full game loop not tested.' if args.mac_callers else 'Complete mobile bootstrap namespace extracted unchanged, with FS/Config/SharedState/log/Debug/postload-flag dependency stubs.' if args.bootstrap else 'Header APIs included unchanged; bootstrap orchestration not tested in this cohort.'),
                       'StringConstructor failure seams call rb_raise before actual Ruby string construction, never C++ throw across MRI.',
                       'External std::string owners measured; no game/native binding callback or full engine executed.',
                       'ASan/UBSan instruments host fixture, not Homebrew MRI; LeakSanitizer disabled. Each child <=15s.']}
    def save():(out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
    save()
    def run(cmd,log,required=None,env=None):
        start=time.monotonic()
        try:
            p=subprocess.run(cmd,capture_output=True,text=True,timeout=15,env=env)
            text=p.stdout+p.stderr;code=p.returncode
        except subprocess.TimeoutExpired as error:text=str(error);code='timeout'
        log.write_text(text);okay=code==0 and(required is None or required in text)
        receipt['results'].append({'name':log.stem,'command':cmd,'exit':code,'pass':okay,
                                   'seconds':time.monotonic()-start,'log':str(log),'logSHA256':sha(log)})
        save()
        if not okay:raise RuntimeError('Failed '+str(log))
        return text
    try:
        info=run([str(args.ruby),'-rrbconfig','-rjson','-e',
                  'puts JSON.generate(RbConfig::CONFIG.slice("rubyhdrdir","rubyarchhdrdir","libdir","LIBRUBYARG_SHARED","RUBY_PROGRAM_VERSION"))'],out/'ruby-info.log')
        config=json.loads(info);receipt['rubyConfig']=config
        receipt['rubyExecutableSHA256']=sha(args.ruby.resolve())
        fixture=frozen/FIX.relative_to(ROOT)
        for engine in (['mkxp-z'] if args.mac_callers else ['mkxp-z-apple-mobile'] if args.bootstrap else ENGINES):
            includes=frozen/'ThirdParty'/engine/'binding'
            for mode,flags in [('plain',[]),('asan-ubsan',['-fsanitize=address,undefined'])]:
                directory=out/engine/mode;directory.mkdir(parents=True)
                if args.bootstrap:
                    bootstrap=(includes/'script-bootstrap.cpp').read_text()
                    (directory/'bootstrap.inc').write_text(bootstrap[bootstrap.index('namespace mkxp {'):])
                    receipt.setdefault('generatedPins',{})[str(directory/'bootstrap.inc')]=sha(directory/'bootstrap.inc')
                    policy=function((includes/'binding-mri.cpp').read_text(),r'^static bool isKnownOptionalNativeScriptError\(')
                    (directory/'optional-error.inc').write_text(policy+'\n')
                    receipt['generatedPins'][str(directory/'optional-error.inc')]=sha(directory/'optional-error.inc')
                if args.mac_callers:
                    source=(includes/'binding-mri.cpp').read_text()
                    postload=function(source,r'^static int runConfiguredPostloadScriptsIfNeeded\(')
                    first=source.index('static bool configuredPostloadScriptsExecuted = false;')
                    last=source.index(postload)+len(postload)
                    main=function(source,r'^RB_METHOD_GUARD\(mriRgssMain\)')
                    main=main.replace('RB_METHOD_GUARD(mriRgssMain)','static VALUE fixture_rgssMain(VALUE self)',1)
                    payload='\n'.join([function(source,r'^static VALUE newStringUTF8\('),source[first:last],
                        function(source,r'^static VALUE rgssMainCb\('),function(source,r'^static VALUE rgssMainRescue\('),
                        '#define RB_UNUSED_PARAM (void)self',main,'#undef RB_UNUSED_PARAM',
                        function(source,r'^static std::string exceptionReportString\('),function(source,r'^static void showExc\(')])
                    (directory/'mac-callers.inc').write_text(payload+'\n')
                    receipt.setdefault('generatedPins',{})[str(directory/'mac-callers.inc')]=sha(directory/'mac-callers.inc')
                binary=directory/'host'
                cmd=['xcrun','clang++','-std=c++17','-O1','-g','-Wall','-Wextra','-Wno-unused-function',
                     '-Wno-unused-parameter','-fno-omit-frame-pointer','-I'+str(directory),'-I'+str(includes),'-I'+str(fixture),
                     '-I'+config['rubyhdrdir'],'-I'+config['rubyarchhdrdir'],*flags,str(fixture/('mac-host.cpp' if args.mac_callers else 'bootstrap-host.cpp' if args.bootstrap else 'host.cpp')),
                     '-L'+config['libdir'],config['LIBRUBYARG_SHARED'],'-Wl,-rpath,'+config['libdir'],'-o',str(binary)]
                run(cmd,directory/'compile.log')
                receipt.setdefault('binaryPins',{})[str(binary)]=sha(binary)
                env=dict(os.environ,ASAN_OPTIONS='detect_leaks=0:abort_on_error=1',UBSAN_OPTIONS='halt_on_error=1')
                for case in (MAC_CASES if args.mac_callers else BOOTSTRAP_CASES if args.bootstrap else CASES):
                    run([str(binary),case,str(fixture/'hostile_formatters.rb')],directory/(case+'.log'),required='PASS '+case,env=env)
        receipt['status']='pass'
    except Exception as error:receipt['status']='failed';receipt['error']=str(error)
    finally:
        receipt['sourcePinsAfter']={str(p):sha(p) for p in sources}
        receipt['inputsUnchanged']=before==receipt['sourcePinsAfter']
        if not receipt['inputsUnchanged']:receipt['status']='failed'
        save()
    print(json.dumps({'status':receipt['status'],'checks':len(receipt['results']),'receipt':str(out/'receipt.json')}))
    return 0 if receipt['status']=='pass' else 1

if __name__=='__main__':raise SystemExit(main())
