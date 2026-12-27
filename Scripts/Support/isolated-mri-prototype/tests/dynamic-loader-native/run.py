#!/usr/bin/env python3
"""Native dynamic-loader boundary only; no MRI, apps, simulator or devices."""
import argparse,hashlib,json,platform,shutil,subprocess,time
from pathlib import Path
HERE=Path(__file__).resolve().parent
PINS={'session-dynamic-loader.c':'1c01b764ca850c9f28414c2ed340b2f7c614f9bb9fbfb52b257d387186ca461f',
      'session-dynamic-loader.h':'1e07821bfceac2a840b8c294bbfc70a8729e78f1f1c2d836d3f2f873ce786e53'}
def sha(path):return hashlib.sha256(path.read_bytes()).hexdigest()
def main():
    ap=argparse.ArgumentParser(description=__doc__);ap.add_argument('--source',type=Path,required=True);ap.add_argument('--output',type=Path,required=True);a=ap.parse_args()
    root=a.source.resolve();out=a.output.resolve()
    if out.exists():ap.error('New evidence directory required')
    for n,h in PINS.items():
        if sha(root/n)!=h:ap.error('Root identity mismatch: '+n)
    out.mkdir(parents=True);frozen=out/'frozen';frozen.mkdir();originals={}
    for p in [root/n for n in PINS]+[HERE/n for n in ['caller.c','host.c','probe.c','run.py','README.md']]:
        originals[str(p)]=sha(p);shutil.copy2(p,frozen/p.name)
    (out/'source-seal.json').write_text(json.dumps({'pins':PINS,'originals':originals},indent=2)+'\n')
    calls=[];cases=[];objects=[];links=[];failure=None
    def call(args,tag,san=False):
        env={'PATH':'/usr/bin:/bin:/usr/sbin:/sbin','LC_ALL':'C','LANG':'C'}
        if san:env.update(ASAN_OPTIONS='detect_leaks=0:halt_on_error=1',UBSAN_OPTIONS='halt_on_error=1:print_stacktrace=1')
        start=time.monotonic();timeout=False
        try:p=subprocess.run([str(x) for x in args],stdin=subprocess.DEVNULL,capture_output=True,env=env,timeout=15);code=p.returncode;stdout=p.stdout;stderr=p.stderr
        except subprocess.TimeoutExpired as e:code=None;timeout=True;stdout=e.stdout or b'';stderr=e.stderr or b''
        (out/(tag+'.stdout.txt')).write_bytes(stdout);(out/(tag+'.stderr.txt')).write_bytes(stderr)
        r={'command':[str(x) for x in args],'exitCode':code,'timeout':timeout,'seconds':round(time.monotonic()-start,4),'stdout':tag+'.stdout.txt','stderr':tag+'.stderr.txt'};calls.append(r)
        if code or timeout:raise RuntimeError('First failure preserved: '+tag)
        return stdout,r
    try:
        for mode,flags in [('plain',[]),('asan-ubsan',['-fsanitize=address,undefined','-fno-omit-frame-pointer'])]:
            common=['xcrun','clang','-O1','-g','-Wall','-Wextra','-Werror','-fvisibility=hidden','-I',frozen]+flags
            image=out/(mode+'-image.dylib');host=out/(mode+'-host');probe=out/(mode+'-probe.dylib');objs=[]
            for name in ['caller.c','session-dynamic-loader.c']:
                obj=out/(mode+'-'+name+'.o');call(common+['-std=c11','-c',frozen/name,'-o',obj],mode+'-compile-'+name,bool(flags));objs.append(obj)
            call(common+['-dynamiclib',*objs,'-install_name',image,'-o',image],mode+'-image-link',bool(flags))
            imports,_=call(['xcrun','dyld_info','-imports',image],mode+'-image-imports');symbols,_=call(['xcrun','nm','-m',image],mode+'-image-symbols')
            callerImports,_=call(['xcrun','nm','-u',objs[0]],mode+'-caller-imports')
            imported={line.split()[-1] for line in callerImports.decode().splitlines() if line.strip()}
            checks={n:{'privateDefinition':any(line.endswith('_'+n) and '(undefined)' not in line and 'non-external' in line for line in symbols.decode().splitlines()),'notImported':('_'+n+' ') not in imports.decode() and not any(line.strip().endswith('_'+n) for line in imports.decode().splitlines()),'callerOrdinaryImport':'_'+n in imported} for n in ['dlopen','dlerror']}
            valid=all(all(v.values()) for v in checks.values());links.append({'mode':mode,'checks':checks,'pass':valid,'imageSHA256':sha(image)})
            if not valid:raise RuntimeError('Ordinary caller/local linkage must pass before execution')
            call(common+['-std=gnu11',frozen/'host.c','-o',host],mode+'-host-build',bool(flags))
            call(common+['-std=c11','-dynamiclib',frozen/'probe.c','-install_name',probe,'-o',probe],mode+'-probe-build',bool(flags))
            private=out/(mode+'-child');private.mkdir();stdout,run=call([host,image,probe,private/'marker',private/'nonexistent-native-host-probe'],mode+'-child',bool(flags))
            lines=[s for s in stdout.decode().splitlines() if s.startswith('CASE ')]
            good=len(lines)==10 and all(' PASS' in s for s in lines) and b'DYNAMIC_LOADER_RESULT PASS cases=10' in stdout and (private/'marker').read_bytes()==b'HOST'
            cases.append({'mode':mode,'pass':good,'cases':lines,'call':run,'markerBytes':'HOST'})
            if not good:raise RuntimeError('Runtime assertions incomplete: '+mode)
        for sdk,target in [('macosx',platform.machine()+'-apple-macos14.0'),('iphoneos','arm64-apple-ios18.0'),('iphonesimulator','arm64-apple-ios18.0-simulator')]:
            obj=out/(sdk+'-module.o');call(['xcrun','--sdk',sdk,'clang','-target',target,'-std=c11','-O2','-Wall','-Wextra','-Werror','-fvisibility=hidden','-I',frozen,'-c',frozen/'session-dynamic-loader.c','-o',obj],sdk+'-module-compile')
            objects.append({'platform':sdk,'sha256':sha(obj),'executed':False})
    except Exception as e:failure=repr(e)
    preserved={p:{'before':h,'after':sha(Path(p)),'unchanged':sha(Path(p))==h} for p,h in originals.items()}
    passed=not failure and len(cases)==2 and len(objects)==3 and all(x['pass'] for x in cases) and all(x['unchanged'] for x in preserved.values())
    receipt={'status':'pass' if passed else 'fail','failure':failure,'scope':'Owned native macOS children, no MRI/apps/simulator/devices','inputs':preserved,'frozen':{str(p.relative_to(frozen)):sha(p) for p in frozen.iterdir() if p.is_file()},'cases':cases,'localLinkage':links,'platformObjects':objects,'calls':calls,'limits':['No concurrent lifecycle init/seal/destroy is authorized; threads joined before destroy','Private errors are destructor-free TSD; same-thread fallback intentionally calls host dlerror and can consume its pending error','Host libdl independence directly checked on MAIN while peer publishes/reads private error, and host loads its own dylib after seal','Bootstrap uses genuine host libSystem callbacks; no raw dynamic code executed by the private loader after seal','Three SDK objects compile-only; no MRI integration or app acceptance','No TSan/LeakSanitizer; plain and ASan/UBSan only']}
    (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n');print(json.dumps({'status':receipt['status'],'failure':failure,'receipt':str(out/'receipt.json')}));return not passed
if __name__=='__main__':raise SystemExit(main())
