#!/usr/bin/env python3
"""Native isolated ENV module tests. No MRI/apps/games/device operations."""
import argparse, hashlib, json, os, shutil, subprocess, time
from pathlib import Path
HERE=Path(__file__).resolve().parent
CORE=HERE.parent.parent
CASES=['invalid-init','empty-init','deepcopy','private-binding','host-interleave','set-unset','put-mutable','tls-stability','invalid-operations','snapshot-table','snapshot-named','snapshot-chain','snapshot-concurrent-release','snapshot-concurrent-destroy']
def sha(path):return hashlib.sha256(path.read_bytes()).hexdigest()
def execute(argv, out, timeout=20, env=None):
    start=time.monotonic()
    try:
        p=subprocess.run([str(x) for x in argv],capture_output=True,timeout=timeout,env=env)
        code=p.returncode;stdout=p.stdout;stderr=p.stderr;timed=False
    except subprocess.TimeoutExpired as e:
        code=None;stdout=e.stdout or b'';stderr=e.stderr or b'';timed=True
    out.with_suffix('.stdout.txt').write_bytes(stdout);out.with_suffix('.stderr.txt').write_bytes(stderr)
    return {'command':[str(x) for x in argv],'exit_code':code,'timed_out':timed,'seconds':round(time.monotonic()-start,3),'stdout':str(out.with_suffix('.stdout.txt')),'stderr':str(out.with_suffix('.stderr.txt'))}
def main():
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('--output',required=True,type=Path);parser.add_argument('--cases',nargs='+',choices=CASES,default=CASES);parser.add_argument('--negative-control',action='store_true',help='Reconstruct mutable read_entries only under output, expected snapshot-table assertion failure');args=parser.parse_args()
    out=args.output.resolve()
    if out.exists():parser.error('Output must not exist; avoid collisions')
    out.mkdir(parents=True);frozen=out/'frozen';frozen.mkdir()
    inputs={}
    for path in [CORE/'session-environment.c',CORE/'session-environment.h',HERE/'host.c',HERE/'cached-caller.c',Path(__file__).resolve()]:
        inputs[str(path)]={'sha256':sha(path)};shutil.copy2(path,frozen/path.name)
    results=[];inspections=[];builds=[]
    forbidden=['_getenv','_setenv','_unsetenv','_putenv','_environ','__NSGetEnviron']
    for profile,flags in [('plain',[]),('asan-ubsan',['-fsanitize=address,undefined','-fno-omit-frame-pointer']),('tsan',['-fsanitize=thread','-fno-omit-frame-pointer'])]:
        d=out/profile;d.mkdir();obj=d/'cached-caller.o';lib=d/'session-environment.dylib';host=d/'host'
        common=['clang','-g','-O1','-Wall','-Wextra','-Werror']+flags
        commands=[common+['-c',frozen/'cached-caller.c','-o',obj],common+['-dynamiclib',frozen/'session-environment.c',obj,'-o',lib],common+[frozen/'host.c','-o',host]]
        good=True
        for index,command in enumerate(commands):
            build=execute(command,d/('build-'+str(index)));build.update(profile=profile);builds.append(build)
            if build['exit_code']!=0 or build['timed_out']:good=False;break
        if not good:continue
        nmobj=execute(['nm','-u',obj],d/'cached-undefined');ex=execute(['xcrun','dyld_info','-exports',lib],d/'exports');imp=execute(['xcrun','dyld_info','-imports',lib],d/'imports');nm=execute(['nm','-u',lib],d/'module-undefined')
        cached=Path(nmobj['stdout']).read_text();exports=Path(ex['stdout']).read_text();imports=Path(imp['stdout']).read_text()+Path(nm['stdout']).read_text()
        # Token matching prevents getenv-containing public API names miscount.
        import re
        token=lambda s,name: bool(re.search(r'(?<![A-Za-z0-9_])'+re.escape(name)+r'(?![A-Za-z0-9_])',s))
        inspection={'profile':profile,'cached_libc_undefined':{n:token(cached,n) for n in forbidden},'forbidden_exported':[n for n in forbidden if token(exports,n)],'forbidden_imported':[n for n in forbidden if token(imports,n)],'commands':[nmobj,ex,imp,nm]}
        inspection['pass']=all(r['exit_code']==0 for r in inspection['commands']) and all(inspection['cached_libc_undefined'].values()) and not inspection['forbidden_exported'] and not inspection['forbidden_imported'];inspections.append(inspection)
        env=dict(os.environ);env['ASAN_OPTIONS']='halt_on_error=1:detect_leaks=0';env['UBSAN_OPTIONS']='halt_on_error=1:print_stacktrace=1';env['TSAN_OPTIONS']='halt_on_error=1'
        for case in args.cases:
            result=execute([host,lib,case],d/case,env=env)
            stdout=Path(result['stdout']).read_text(errors='replace')
            result.update(profile=profile,case=case,pass_=result['exit_code']==0 and not result['timed_out'] and 'ENV_NATIVE_PASS case='+case in stdout and 'ENV_NATIVE_UNLOAD noLoad=0' in stdout);results.append(result)
    controls=[]
    if args.negative_control:
        d=out/'negative-mutable-read-table';d.mkdir();source=d/'session-environment.c';lib=d/'session-environment.dylib'
        text=(frozen/'session-environment.c').read_text();old='return read->entries;';new='(void)read; return environ; /* reconstructed negative: mutable table */'
        if text.count(old)!=1:raise RuntimeError('Negative control requires one exact read_entries body')
        source.write_text(text.replace(old,new))
        build=execute(['clang','-g','-O1','-Wall','-Wextra','-Werror','-I',frozen,'-dynamiclib',source,out/'plain/cached-caller.o','-o',lib],d/'build');builds.append(dict(build,profile='negative-mutable-read-table'))
        control={'label':'reconstructed-mutable-read-table','source':str(source),'sourceSHA256':sha(source),'originalSHA256':sha(frozen/'session-environment.c'),'replacement':{'before':old,'after':new},'build':build,'pass':False}
        if build['exit_code']==0 and not build['timed_out']:
            result=execute([out/'plain/host',lib,'snapshot-table'],d/'snapshot-table');stderr=Path(result['stderr']).read_text(errors='replace');stdout=Path(result['stdout']).read_text(errors='replace')
            control['result']=result;control['pass']=result['exit_code']==1 and not result['timed_out'] and 'expression=snapshot_table_matches(read)' in stderr and 'ENV_NATIVE_PASS' not in stdout
        controls.append(control)
    for path,record in inputs.items():record['after_sha256']=sha(Path(path));record['unchanged']=record['after_sha256']==record['sha256']
    good=len(results)==len(args.cases)*3 and all(r['pass_'] for r in results) and len(inspections)==3 and all(r['pass'] for r in inspections) and all(r['unchanged'] for r in inputs.values()) and all(r['pass'] for r in controls)
    receipt={'status':'pass' if good else 'fail','scope':'real source frozen native Mach-O module, host process separate; no MRI','inputs':inputs,'cases':results,'builds':builds,'inspections':inspections,'negativeControls':controls,'artifacts':{str(p):sha(p) for p in out.rglob('*') if p.is_file()},'limits':['MRI allocator-zone lifetime not present in these native module tests','No Ruby ENV API behavior, Ruby GC owner or MRI core integration tested','No snapshot growth/bounded-memory claim','putenv mutable storage requires caller synchronization and lifetime','Raw environ enumeration concurrency not exercised outside interpreter lock','Destroy and dlclose occur only after mutation worker join; stale read pointers are never used after release or destruction','LeakSanitizer is explicitly disabled on macOS; successful release/destroy plus ASan is not a leak audit']}
    (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
    for r in results:print(('PASS' if r['pass_'] else 'FAIL')+' '+r['profile']+' '+r['case']+' exit='+str(r['exit_code']))
    for r in inspections:print(('PASS' if r['pass'] else 'FAIL')+' symbols '+r['profile'])
    for r in controls:print(('PASS' if r['pass'] else 'FAIL')+' negative '+r['label'])
    print('Receipt: '+str(out/'receipt.json'));return 0 if good else 1
if __name__=='__main__':raise SystemExit(main())
