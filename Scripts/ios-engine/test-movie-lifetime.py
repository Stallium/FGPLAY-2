#!/usr/bin/env python3
"""Exact Movie methods/header with explicit SDL/OpenAL/Theora/Bitmap stubs; native Mac only."""
import argparse, hashlib, importlib.util, json, os, re, shutil, signal, subprocess, time
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
SRC=ROOT/'ThirdParty/mkxp-z-apple-mobile/src'
MOVIE=SRC/'display/movie.cpp'
HEADER=SRC/'display/movie.h'
FIXTURE=ROOT/'Tests/Fixtures/NativeMovieLifetime/movie_lifetime.cpp'
PIN='86dfc962d5e965b705ac745b64fc13f36bf2d1959bf9188b1aa7ff5b6608dd47'
CASES=['destructor-empty','destructor-one','destructor-many','worker-blocked','decode-start-failure','decode-no-video','first-packet-preserved','audio-mutex-failure','audio-thread-failure','buffer-consumed-on-transfer','buffer-allocation-failure','play-complete-packet-order']
spec=importlib.util.spec_from_file_location('real_disposal_extractor',ROOT/'Scripts/ios-engine/test-resource-disposal.py')
extractor=importlib.util.module_from_spec(spec);spec.loader.exec_module(extractor)
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def main():
    ap=argparse.ArgumentParser(description=__doc__);ap.add_argument('--output',type=Path,required=True);a=ap.parse_args();out=a.output.resolve()
    if out.exists():ap.error('New evidence directory required')
    if sha(MOVIE)!=PIN:ap.error('Root accepted movie source pin mismatch')
    out.mkdir(parents=True);frozen=out/'frozen';frozen.mkdir();records=[];failure=None
    paths=[MOVIE,HEADER,SRC/'util/sdl-util.h',SRC/'theoraplay/theoraplay.h',SRC/'theoraplay/theoraplay.c',SRC/'audio/alstream.h',SRC/'audio/al-util.h',FIXTURE,Path(__file__).resolve(),ROOT/'Scripts/ios-engine/test-resource-disposal.py']
    pins={str(p):sha(p) for p in paths}
    for p in paths:shutil.copy2(p,frozen/p.name)
    compiledFixture=out/'movie-fixture.cpp';shutil.copy2(FIXTURE,compiledFixture)
    includes=out/'include';includes.mkdir();(includes/'theoraplay').mkdir();shutil.copy2(HEADER,includes/'movie.h');shutil.copy2(SRC/'theoraplay/theoraplay.h',includes/'theoraplay/theoraplay.h')
    signatures=['static long readMovie(THEORAPLAY_Io *io, void *buf, long buflen)','static void closeMovie(THEORAPLAY_Io *io)',
                'Movie::Movie(bool skippable_)','Movie::~Movie()','static bool prepShouldAbort(Uint32 startTicks)',
                'bool Movie::preparePlayback()','void Movie::queueAudioPacket(const THEORAPLAY_AudioPacket *audio)',
                'void Movie::bufferMovieAudio(THEORAPLAY_Decoder *decoder, const Uint32 now)','void Movie::streamMovieAudio()',
                'bool Movie::startAudio(float volume)','void Movie::play(float volume)']
    source=MOVIE.read_text();constants=re.findall(r'^static const Uint32 PREP_TIMEOUT_MS = [^;]+;',source,re.M)
    if len(constants)!=1:raise ValueError('Timeout constant ambiguous')
    bodies=[extractor.function(source,s) for s in signatures]
    extracted=out/'source-extracted-movie.inc';extracted.write_text(constants[0]+'\n\n'+'\n\n'.join(bodies)+'\n')
    # Real AtomicFlag and thread trampoline/template, stub only their SDL calls.
    sdl=(SRC/'util/sdl-util.h').read_text();atomic=extractor.function(sdl,'struct AtomicFlag')+';'
    templates=[extractor.function(sdl,s) for s in ['template<class C, void (C::*func)()>\nint __sdlThreadFun(void *obj)',
                 'template<class C, void (C::*func)()>\nSDL_Thread *createSDLThread(C *obj, const std::string &name = std::string())']]
    (includes/'sdl-util.h').write_text('#pragma once\n'+atomic+'\n'+'\n'.join(templates)+'\n')
    for name in ['util.h','SDL.h','SDL_thread.h','SDL_mutex.h']:(includes/name).write_text('#pragma once\n')
    # Extract the actual iOS value used in the header, not a rewritten class.
    buffers=re.findall(r'^#define STREAM_BUFS 6$',(SRC/'audio/alstream.h').read_text(),re.M)
    sleep=re.findall(r'^#define AUDIO_SLEEP 10$',(SRC/'audio/al-util.h').read_text(),re.M)
    if len(buffers)!=1 or len(sleep)!=1:raise ValueError('iOS constants missing/ambiguous')
    (includes/'alstream.h').write_text('#pragma once\n'+buffers[0]+'\n'+sleep[0]+'\n')
    (includes/'filesystem.h').write_text('#pragma once\nstruct FileSystem { struct OpenHandler {}; };\n')
    extraction=[{'signature':signature,'sha256':hashlib.sha256(body.encode()).hexdigest(),'startLine':source[:source.index(body)].count('\n')+1} for signature,body in zip(signatures,bodies)]
    def call(command,name,timeout=30,env=None):
        started=time.monotonic();environment={'PATH':'/usr/bin:/bin:/usr/sbin:/sbin'};environment.update(env or {})
        child=subprocess.Popen(list(map(str,command)),stdout=subprocess.PIPE,stderr=subprocess.PIPE,env=environment,start_new_session=True);timed=False
        try:stdout,stderr=child.communicate(timeout=timeout)
        except subprocess.TimeoutExpired:timed=True;os.killpg(child.pid,signal.SIGKILL);stdout,stderr=child.communicate()
        op=out/(name+'.stdout.txt');ep=out/(name+'.stderr.txt');op.write_bytes(stdout);ep.write_bytes(stderr)
        return {'command':list(map(str,command)),'exit':child.returncode,'timeout':timed,'seconds':round(time.monotonic()-started,3),'stdout':str(op),'stderr':str(ep)}
    try:
        for mode,flags,env in [('plain',[],{}),('asan-ubsan',['-fsanitize=address,undefined','-fno-sanitize-recover=all'],{'ASAN_OPTIONS':'detect_leaks=0:halt_on_error=1','UBSAN_OPTIONS':'halt_on_error=1'})]:
            binary=out/('movie-'+mode);build=call(['xcrun','clang++','-std=c++14','-O1','-g','-Wall','-Wextra','-Werror','-Wno-unused-function','-Wno-unused-parameter','-pthread','-fno-omit-frame-pointer','-I',includes,'-I',out,compiledFixture,'-o',binary]+flags,'build-'+mode)
            build.update(kind='build',mode=mode,pass_=build['exit']==0 and not build['timeout']);build['pass']=build.pop('pass_');records.append(build)
            if not build['pass']:raise RuntimeError('First build failure: '+mode)
            build['binarySHA256']=sha(binary)
            for case in CASES:
                result=call([binary,case],mode+'-'+case,10,env);stdout=Path(result['stdout']).read_text();stderr=Path(result['stderr']).read_text()
                result.update(kind='case',mode=mode,case=case,pass_=result['exit']==0 and not result['timeout'] and stdout.strip()=='PASS '+case and not any(s in stderr for s in ['ERROR: AddressSanitizer','runtime error:']));result['pass']=result.pop('pass_');records.append(result)
                print(mode+' '+case+' '+('PASS' if result['pass'] else 'FAIL'),flush=True)
                if not result['pass']:raise RuntimeError('First case failure: '+mode+' '+case)
    except Exception as error:failure=repr(error)
    unchanged={p:{'before':h,'after':sha(Path(p)),'unchanged':h==sha(Path(p))} for p,h in pins.items()}
    passed=not failure and sum(r['kind']=='case' for r in records)==len(CASES)*2 and all(r['pass'] for r in records) and all(x['unchanged'] for x in unchanged.values())
    receipt={'status':'pass' if passed else 'fail','scope':__doc__,'failure':failure,'sources':unchanged,'extractedMethods':extraction,
             'generatedSHA256':{str(p.relative_to(out)):sha(p) for p in list(includes.rglob('*'))+[extracted] if p.is_file()},'records':records,
             'limits':['Production Movie class declaration/header is copied unchanged; private exposed only by test macro',
                       'Exact methods, AtomicFlag and SDL thread templates extracted; no copied/reimplemented Movie lifetime logic',
                       'SDL/OpenAL/Theora/Bitmap/SharedState are explicit stubs; no decoder/video/audio/rendering performed',
                       'Worker-blocked uses real pthread held over real pthread mutex; SDL_WaitThread stub performs real pthread_join',
                       'streamMovieAudio exact body is compiled but not run; exact play runs 3 iterations against decoder/video/graphics stubs and idle real pthread',
                       'Test-only malloc seam fails exactly one queue allocation; unlock hook consumes/frees packet immediately at transfer; producer methods remain exact',
                       'Decode failure stub implements ownership documented by real THEORAPLAY_startDecode close-on-failure source; not real codec failure injection',
                       'iOS STREAM_BUFS=6 tested on Mac harness; original TU iOS/sim compile receipt belongs to root',
                       'LeakSanitizer disabled; heap leak absence not claimed beyond tracked packet/node cleanup and ASan memory checks',
                       'No unsafe old destructor negative execution or app/MRI/simulator/device/performance acceptance']}
    (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n');print(out/'receipt.json');return 0 if passed else 1
if __name__=='__main__':raise SystemExit(main())
