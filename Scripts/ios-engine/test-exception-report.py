#!/usr/bin/env python3
"""Compile the real exception collector against real MRI headers and run synthetic cases."""
import argparse,datetime,hashlib,json,os,re,signal,subprocess,sys
from pathlib import Path
REPO=Path(__file__).resolve().parents[2]

def sha(path):return hashlib.sha256(path.read_bytes()).hexdigest()
def run(argv,logs,timeout):
    p=subprocess.Popen([str(a) for a in argv],stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True,start_new_session=True)
    timed=False
    try:stdout,stderr=p.communicate(timeout=timeout)
    except subprocess.TimeoutExpired:
        timed=True;os.killpg(p.pid,signal.SIGKILL);stdout,stderr=p.communicate()
    out=logs.with_suffix('.stdout');err=logs.with_suffix('.stderr');out.write_text(stdout);err.write_text(stderr)
    return {'argv':[str(a) for a in argv],'exit':p.returncode,'timedOut':timed,'stdout':str(out),'stderr':str(err),'stdoutSHA':sha(out),'stderrSHA':sha(err),'text':stdout}

def main():
    ap=argparse.ArgumentParser(description=__doc__)
    for v in ['18','19','31']:ap.add_argument('--mri'+v+'-root',type=Path,required=True,help='fresh pure runtime build directory with rubyNN source/dylib')
    ap.add_argument('--fixture',type=Path,help='explicit frozen Ruby cases matching a historical helper negative control')
    ap.add_argument('--simulator',required=True);ap.add_argument('--output',type=Path,required=True);ap.add_argument('--versions',nargs='+',choices=['18','19','31'],default=['18','19','31']);ap.add_argument('--helper-header',type=Path,help='explicit frozen old header for a negative control');ap.add_argument('--expect-trace-failure',action='store_true',help='MRI18 old-header negative: escaped collect must be caught by test outer protection');a=ap.parse_args()
    if a.expect_trace_failure and (a.versions!=['18'] or not a.helper_header):ap.error('Negative trace mode requires --versions18 and an explicit frozen header')
    if a.output.exists():ap.error('Output already exists: refusing overwrite')
    a.output.mkdir(parents=True);frozen=a.output/'frozen';frozen.mkdir()
    fixture=a.fixture.resolve() if a.fixture else REPO/'Tests/Fixtures/NativeExceptions/exception_cases.rb'
    expected_cases=len(re.findall(r'^report_case\(',fixture.read_text(),re.MULTILINE))
    if expected_cases==0:ap.error('Fixture has no declared cases')
    sources=[REPO/'Tests/Fixtures/NativeExceptions/exception_host.cpp',fixture,(a.helper_header.resolve() if a.helper_header else REPO/'ThirdParty/mkxp-z-apple-mobile/binding/exception-report.h'),REPO/'ThirdParty/mkxp-z-apple-mobile/binding/binding-util.h',REPO/'ThirdParty/mkxp-z-apple-mobile/src/util/exception.h',Path(__file__)]
    receipt={'createdUTC':datetime.datetime.now(datetime.timezone.utc).isoformat(),'scope':'Pure real MRI + actual exception-report header; no app/device/game execution','simulator':a.simulator,'expectedTraceNegative':a.expect_trace_failure,'expectedCaseCount':expected_cases,'sources':{},'versions':[]}
    for p in sources:(frozen/p.name).write_bytes(p.read_bytes());receipt['sources'][str(p)]={'sha256':sha(p),'frozen':str(frozen/p.name)}
    host=REPO/'Tests/Fixtures/NativeExceptions/exception_host.cpp'
    for v in a.versions:
        root=getattr(a,'mri'+v+'_root').resolve();source=root/('ruby'+v);lib=root/('ruby'+v+'-session-zone.dylib');directory=a.output/('ruby'+v);directory.mkdir();exe=directory/'exception-host'
        includes=['-I',str(source)] if v=='18' else ['-I',str(source/'include'),'-I',str(source/'.ext/include'/('aarch64-darwin' if v=='19' else 'arm64-darwin'))]
        major,minor=('1',v[-1]) if v in ['18','19'] else ('3','1')
        cmd=['xcrun','--sdk','iphonesimulator','clang++','-target','arm64-apple-ios18.0-simulator','-std=c++14','-O1','-Wall','-Wextra','-DMKXPZ_RUBY_VERSION_MAJOR='+major,'-DMKXPZ_RUBY_VERSION_MINOR='+minor,*includes,'-I',str(REPO/'ThirdParty/mkxp-z-apple-mobile/binding'),'-I',str(REPO/'ThirdParty/mkxp-z-apple-mobile/src/util'),str(host),str(lib),'-o',str(exe)]
        cmd.insert(7,'-DRPGMR_EXCEPTION_REPORT_HEADER=\"'+str(sources[2])+'\"')
        before=sha(lib);entry={'version':v,'library':str(lib),'librarySHA':before,'helperSHA':sha(sources[2]),'build':run(cmd,directory/'build',45)}
        if entry['build']['exit']==0:
            entry['execute']=run(['xcrun','simctl','spawn',a.simulator,str(exe.resolve()),str(fixture)]+(['negative-trace'] if a.expect_trace_failure else []),directory/'cases',20)
            entry['casePassCount']=entry['execute']['text'].count(' PASS state=0 errinfoSame=1')
            entry['pass']=entry['execute']['exit']==0 and not entry['execute']['timedOut'] and entry['casePassCount']==expected_cases and ('SUMMARY total='+str(expected_cases)+' failed=0 rubyCleanup=0') in entry['execute']['text']
            if v=='18':entry['pass']=entry['pass'] and ('TRACE_ERRINFO negative='+str(int(a.expect_trace_failure))+' ') in entry['execute']['text'] and 'untraceState=0 pass=1' in entry['execute']['text']
        else:entry['pass']=False
        entry['librarySHAAfter']=sha(lib);entry['sourcesUnchanged']=all(sha(Path(p))==e['sha256'] for p,e in receipt['sources'].items());entry['pass']=entry['pass'] and before==entry['librarySHAAfter'] and entry['sourcesUnchanged'];receipt['versions'].append(entry)
        (a.output/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n');print(('PASS' if entry['pass'] else 'FAIL')+' MRI'+v,flush=True)
        if not entry['sourcesUnchanged']:break
    receipt['allPass']=len(receipt['versions'])==len(a.versions) and all(x['pass'] for x in receipt['versions']);(a.output/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n');return 0 if receipt['allPass'] else 1
if __name__=='__main__':sys.exit(main())
