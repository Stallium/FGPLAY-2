#!/usr/bin/env python3
"""Compile exact runtime activity functions/state/session-reset; tiny functional probes only."""
import argparse,pathlib,hashlib,json,subprocess,re
ROOT=pathlib.Path(__file__).resolve().parents[2]; SRC=ROOT/'ThirdParty/mkxp-z-apple-mobile/src/app_bridge.cpp'; HDR=SRC.with_suffix('.h')
PRE='''#include <mutex>\n#include <atomic>\n#include <thread>\n#include <vector>\n#include <cmath>\n#include <limits>\n#include <cassert>\nstatic std::atomic<bool> enabled{true};\nint mkxp_getFrameDiagnosticsEnabled(){return enabled.load();}\n'''
TEST=r'''
struct Values {double resource=0,wall=0,cpu=0;unsigned resources=0,gc=0,coverage=0;};
static Values take(){Values v;mkxp_takeRuntimeActivityWithCPU(&v.resource,&v.resources,&v.wall,&v.gc,&v.cpu,&v.coverage);return v;}
static void empty(){auto v=take();assert(v.resource==0 &&v.wall==0 &&v.cpu==0 &&v.resources==0&&v.gc==0&&v.coverage==0);}
int main(){
 empty();
 mkxp_recordRuntimeActivity(1,80);auto old=take();assert(old.wall==80&&old.gc==1&&old.cpu==0&&old.coverage==0);empty();
 mkxp_recordRuntimeGCActivity(80,4);mkxp_recordRuntimeGCActivity(20,2);auto all=take();assert(all.wall==100&&all.cpu==6&&all.gc==2&&all.coverage==2);empty();
 mkxp_recordRuntimeGCActivity(1,-1);mkxp_recordRuntimeGCActivity(2,std::numeric_limits<double>::quiet_NaN());mkxp_recordRuntimeGCActivity(4,std::numeric_limits<double>::infinity());auto missing=take();assert(missing.wall==7&&missing.gc==3&&missing.cpu==0&&missing.coverage==0);
 mkxp_recordRuntimeGCActivity(0,0);auto zero=take();assert(zero.gc==1&&zero.coverage==1&&zero.wall==0&&zero.cpu==0);
 for(double invalid:{-1.0,std::numeric_limits<double>::quiet_NaN(),std::numeric_limits<double>::infinity()}){mkxp_recordRuntimeGCActivity(invalid,4);mkxp_recordRuntimeActivity(0,invalid);mkxp_recordRuntimeActivity(1,invalid);}mkxp_recordRuntimeActivity(99,5);empty();
 enabled=false;mkxp_recordRuntimeGCActivity(10,1);mkxp_recordRuntimeActivity(0,3);mkxp_recordRuntimeActivity(1,3);empty();enabled=true;
 mkxp_recordRuntimeActivity(0,7);mkxp_recordRuntimeGCActivity(9,1);double rs,gs;unsigned rn,gn;mkxp_takeRuntimeActivity(&rs,&rn,&gs,&gn);assert(rs==7&&rn==1&&gs==9&&gn==1);empty();
 mkxp_recordRuntimeActivity(0,7);mkxp_recordRuntimeGCActivity(9,1);resetForSession();empty();
 std::atomic<unsigned> done{0};std::vector<std::thread> writers;
 for(unsigned i=0;i<4;++i)writers.emplace_back([&](){for(unsigned j=0;j<1000;++j){mkxp_recordRuntimeGCActivity(1,.5);mkxp_recordRuntimeActivity(0,2);}++done;});
 Values total;auto add=[&](Values v){assert(v.gc==v.coverage && v.wall==v.gc && v.cpu==v.gc*.5 && v.resource==v.resources*2.0);total.resource+=v.resource;total.wall+=v.wall;total.cpu+=v.cpu;total.resources+=v.resources;total.gc+=v.gc;total.coverage+=v.coverage;};
 while(done.load()!=4){add(take());std::this_thread::yield();}for(auto &t:writers)t.join();add(take());assert(total.gc==4000&&total.coverage==4000&&total.wall==4000&&total.cpu==2000&&total.resources==4000&&total.resource==8000);empty();
}
'''
def extract(text,name):
 m=re.search(r'void '+name+r'\s*\(',text);assert m,name;start=m.start();beg=text.index('{',m.end());depth=1;i=beg+1
 while depth:
  depth += (text[i]=='{')-(text[i]=='}');i+=1
 return text[start:i]
def main():
 p=argparse.ArgumentParser(description=__doc__);p.add_argument('--output',type=pathlib.Path,required=True);a=p.parse_args();assert not a.output.exists();a.output.mkdir(parents=True)
 text=SRC.read_text();header=HDR.read_text();names=['mkxp_recordRuntimeActivity','mkxp_takeRuntimeActivity','mkxp_recordRuntimeGCActivity','mkxp_takeRuntimeActivityWithCPU'];blocks=[extract(text,n)for n in names]
 for n in names:assert n+'(' in header,n
 start=text.index('static std::mutex s_activityMutex;');end=text.index('\n\n',start);state=text[start:end]
 reset=re.findall(r'\{ std::lock_guard<std::mutex> lock\(s_activityMutex\); s_resourceMilliseconds = s_gcMilliseconds = 0; s_resourceCount = s_gcCount = 0; s_gcCPUMilliseconds = 0; s_gcCPUSamples = 0; \}',text);assert len(reset)==1
 declarations='\n'.join(re.search(r'void '+n+r'\s*\([^;]*;',header).group(0)for n in names)
 source=PRE+state+'\n'+declarations+'\n'+'\n'.join(blocks)+'\nvoid resetForSession() '+reset[0]+TEST
 frozen=a.output/'actual-activity.cpp';frozen.write_text(source);receipt={'status':'STARTED','sourceSHA256':hashlib.sha256(SRC.read_bytes()).hexdigest(),'headerSHA256':hashlib.sha256(HDR.read_bytes()).hexdigest(),'source':str(SRC),'extractedHeaderDeclarations':declarations,'extractedState':state,'sessionResetExact':reset[0],'results':[],'limits':['Exact functions/state/reset, enabled flag stub; no game/app/device.','Concurrency totals probe mutex accounting; ASan/UBSan do not prove absence of all data races.','Missing CPU is raw0+coverage0 at bridge; diagnostics maps unavailable/partial coverage to -1.']}
 try:
  for variant,flags in [('plain',[]),('asan-ubsan',['-fsanitize=address,undefined','-fno-sanitize-recover=all'])]:
   exe=a.output/variant;argv=['xcrun','clang++','-std=c++14','-O1','-pthread',*flags,str(frozen),'-o',str(exe)];r=subprocess.run(argv,capture_output=True,text=True,timeout=30);(a.output/(variant+'-compile.log')).write_text(r.stdout+r.stderr);assert r.returncode==0,r.stderr;r=subprocess.run([str(exe)],capture_output=True,text=True,timeout=15);(a.output/(variant+'.log')).write_text(r.stdout+r.stderr);receipt['results'].append({'variant':variant,'argv':argv,'exitCode':r.returncode});assert r.returncode==0,r.stderr
  receipt['sourceStable']=hashlib.sha256(SRC.read_bytes()).hexdigest()==receipt['sourceSHA256']and hashlib.sha256(HDR.read_bytes()).hexdigest()==receipt['headerSHA256'];assert receipt['sourceStable'];receipt['status']='PASS_EXACT_ACTIVITY_ACCOUNTING'
 finally:(a.output/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
 print(receipt['status'])
if __name__=='__main__':main()
