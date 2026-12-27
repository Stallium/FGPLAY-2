#!/usr/bin/env python3
"""Pinned Mac lifecycle/TLS validation of the real private TIME boundary."""
from pathlib import Path
import argparse, hashlib, json, re, shutil, subprocess, time
HERE=Path(__file__).resolve().parent
MODULE=HERE.parents[1]
PINS={'session-time-interpose.c':'eb895281e946758ffa2f850c45f81f54e5a8f6504e8324d8fb80584cb68945c0',
      'session-time.h':'9457b115ae08dbd5179a667643725c18dde7e4f26d38c7a7f1b8c74f02400f5a'}
OBJECTS=['session-time-interpose.c','session-environment.c','session-time-zone.c',
         'session-time-format.c','session-locale.c','caller.c']
EXPORTS=['rpgmr_session_environment_initialize','rpgmr_session_environment_destroy',
         'rpgmr_session_time_abi','rpgmr_session_time_initialize','rpgmr_session_time_destroy',
         'rpgmr_session_time_ready','rpgmr_session_time_buffer_count',
         'fixture_localtime','fixture_gmtime','fixture_localtime_r','fixture_gmtime_r',
         'fixture_mktime','fixture_timegm','fixture_tzset','fixture_strftime',
         'fixture_codeset','fixture_set_tz','fixture_get_tz']
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()

def main():
    ap=argparse.ArgumentParser(description=__doc__);ap.add_argument('--output',type=Path,required=True);a=ap.parse_args()
    out=a.output.resolve()
    if out.exists():ap.error('New output directory required')
    for name,expected in PINS.items():
        if sha(MODULE/name)!=expected:ap.error('Assigned pin mismatch '+name)
    names=['session-time-interpose.c','session-time.h','session-environment.c','session-environment.h',
           'session-time-zone.c','session-time-zone.h','session-time-format.c','session-time-format.h',
           'session-time-format-internal.h','session-locale.c','session-locale.h']
    sources={name:MODULE/name for name in names}
    for folder in ['vendor/tzcode2026e','vendor/darwin-strftime']:
        for p in (MODULE/folder).rglob('*'):
            if p.is_file():sources[str(p.relative_to(MODULE))]=p
    for name in ['caller.c','host.c','run.py']:sources[name]=HERE/name
    before={str(p):sha(p) for p in sources.values()}
    frozen=out/'frozen';frozen.mkdir(parents=True)
    for name,p in sources.items():
        dest=frozen/name;dest.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(p,dest)
    (frozen/'exports.txt').write_text('\n'.join('_'+name for name in EXPORTS)+'\n')
    receipt={'status':'frozen','scope':'Mac native DSO RTLD_LOCAL; no MRI/app/sim/device',
             'sourceSHA256':before,'frozen':{name:sha(frozen/name) for name in sources},
             'assignedPins':PINS,'calls':[],'cases':[],
             'limits':['Finite lifecycle and two joined TLS workers; TIME destroy counts buffers, not arbitrary reentrant callers',
                       'No matrix formatter repetition or direct asctime/ctime checks; graphics owns those',
                       'Host global TZ/locale configured only at disposable CLI startup, then untouched',
                       'Sanitizer leak detector disabled; not general allocator/leak acceptance']}
    def save():(out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
    save();print('FROZEN '+str(out/'receipt.json'),flush=True)
    def call(argv,tag,env=None):
        start=time.monotonic();p=subprocess.run([str(x) for x in argv],capture_output=True,timeout=60,env=env)
        (out/(tag+'.stdout.txt')).write_bytes(p.stdout);(out/(tag+'.stderr.txt')).write_bytes(p.stderr)
        receipt['calls'].append({'argv':[str(x) for x in argv],'exit':p.returncode,'seconds':time.monotonic()-start,
                                 'stdout':tag+'.stdout.txt','stderr':tag+'.stderr.txt'});save()
        if p.returncode:raise RuntimeError(tag+' exit='+str(p.returncode))
        return p.stdout.decode(errors='replace'),p.stderr.decode(errors='replace')
    try:
        for mode,flags in [('plain',[]),('asan-ubsan',['-fsanitize=address,undefined','-fno-omit-frame-pointer'])]:
            case=out/mode;case.mkdir();common=['xcrun','clang','-std=c11','-O2','-g','-Wall','-Wextra','-Werror',*flags]
            objects=[]
            for name in OBJECTS+['host.c']:
                obj=case/(name+'.o');call(common+['-fvisibility=hidden','-I',frozen,'-c',frozen/name,'-o',obj],mode+'-compile-'+name)
                if name!='host.c':objects.append(obj)
            image=case/'time.dylib';host=case/'host'
            call(common+['-dynamiclib',*objects,'-Wl,-exported_symbols_list,'+str(frozen/'exports.txt'),'-o',image],mode+'-link-image')
            call(common+[case/'host.c.o','-o',host],mode+'-link-host')
            imports,_=call(['nm','-u',image],mode+'-image-imports')
            exports,_=call(['nm','-gU',image],mode+'-image-exports')
            caller,_=call(['nm','-u',case/'caller.c.o'],mode+'-caller-imports')
            expected={'_'+name for name in ['localtime','gmtime','localtime_r','gmtime_r','mktime','timegm','tzset','strftime','nl_langinfo','getenv','setenv','unsetenv']}
            callerSymbols={x.split()[-1] for x in caller.splitlines() if x.split()}
            imageSymbols={x.split()[-1] for x in imports.splitlines() if x.split()}
            assert expected<=callerSymbols,expected-callerSymbols
            assert not expected&imageSymbols,expected&imageSymbols
            assert not {'_setlocale','_uselocale','_strftime_l','_asctime','_ctime'}&imageSymbols
            assert {x.split()[-1] for x in exports.splitlines() if x.split()}=={'_'+name for name in EXPORTS}
            env={'PATH':'/usr/bin:/bin','LANG':'C','LC_ALL':'C'}
            if flags:env.update(ASAN_OPTIONS='detect_leaks=0:halt_on_error=1',UBSAN_OPTIONS='halt_on_error=1:print_stacktrace=1')
            stdout,stderr=call([host,image],mode+'-run',env)
            assert 'TIME_ADAPTER_RESULT PASS' in stdout
            assert not re.search(r'AddressSanitizer|runtime error:',stderr)
            receipt['cases'].append({'mode':mode,'pass':True,'stdout':stdout,'stderr':stderr,
                                     'hostSHA256':sha(host),'imageSHA256':sha(image),
                                     'callerSHA256':sha(case/'caller.c.o'),'allObjectsWerror':True,
                                     'callerLocalBindingsConfirmed':True});save();print(stdout.strip(),flush=True)
        receipt['status']='pass'
    except Exception as error:
        receipt['status']='fail';receipt['failure']=repr(error)
    finally:
        receipt['liveSourcesAfter']={p:sha(Path(p)) for p in before}
        receipt['sourceChanges']={p:{'before':h,'after':receipt['liveSourcesAfter'][p]} for p,h in before.items() if receipt['liveSourcesAfter'][p]!=h}
        receipt['sourcesUnchanged']=not receipt['sourceChanges']
        if receipt['sourceChanges']:receipt['status']='fail'
        save()
    print(receipt['status']+' '+str(out/'receipt.json'),flush=True)
    return 0 if receipt['status']=='pass' else 1
if __name__=='__main__':raise SystemExit(main())
