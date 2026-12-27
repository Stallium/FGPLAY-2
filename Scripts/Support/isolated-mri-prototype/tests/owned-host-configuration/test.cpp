#include "extracted.cpp"
#include <thread>
#include <condition_variable>
#include <iostream>
#include <vector>
#include <cassert>
#include <unistd.h>
static unsigned checks;
#define CHECK(x) do {++checks;if(!(x)){std::cerr<<"CHECK_FAILED "<<__LINE__<<" "<<#x<<"\n";return 42;}}while(0)
static const char *keys[]={"MKXPZ_CERTIFIED_RUNTIME_PROFILE","RPGMR_NETWORK_POLICY","MKXPZ_AUDIO_OUTPUT_LIMITER","MKXPZ_AUDIO_SE_RESAMPLER","MKXPZ_AUDIO_DIAGNOSTICS"};
#if defined(RPGMR_DYNAMIC_SESSION)
static bool host0(){for(auto k:keys){const char *v=getenv(k);if(!v||std::strcmp(v,"HOST0"))return false;}return true;}
static bool host1(){if(getenv(keys[0]))return false;for(int i=1;i<5;++i){const char *v=getenv(keys[i]);if(!v||std::strcmp(v,"HOST1"))return false;}return true;}
#endif
static MKXPSessionConfig config(const char *profile,const char *resampler,bool active){
    MKXPSessionConfig c{};c.certifiedProfileIdentifier=profile;c.audioEffectResampler=resampler;
    c.networkPolicy=active?MKXP_NETWORK_CERTIFIED_OFFLINE:MKXP_NETWORK_DEFAULT;
    c.audioOutputLimiterEnabled=active;c.audioDiagnosticsEnabled=active;return c;
}
static bool equal(const RPGMRRuntimeSessionOptions &s,const char *profile,const char *resampler,bool active){return s.certifiedProfile==profile&&s.audioEffectResampler==resampler&&s.certifiedOffline==active&&s.audioOutputLimiter==active&&s.audioDiagnostics==active;}
static bool tuple(const RPGMRRuntimeSessionOptions &s){return equal(s,"pokemon_realidea","bsinc24",true)||equal(s,"","default",false);}
int main(int argc,char **argv){
    (void)argc;(void)argv;
    for(auto k:keys)CHECK(!setenv(k,"HOST0",1));
    auto initial=mkxp_copyRuntimeSessionOptions();CHECK(equal(initial,"","default",false));
    mkxp_applySessionConfig(nullptr);CHECK(equal(mkxp_copyRuntimeSessionOptions(),"","default",false));
    std::string longProfile(8192,'P'),longResampler(8192,'R');
    char *p=strdup(longProfile.c_str()),*r=strdup(longResampler.c_str());CHECK(p&&r);
    auto owned=config(p,r,true);mkxp_applySessionConfig(&owned);
    memset(p,'X',longProfile.size());memset(r,'Y',longResampler.size());free(p);free(r);
    auto retainedLong=mkxp_copyRuntimeSessionOptions();CHECK(equal(retainedLong,longProfile.c_str(),longResampler.c_str(),true));
#if defined(RPGMR_DYNAMIC_SESSION)
    CHECK(host0());
#endif
    auto a=config("pokemon_realidea","bsinc24",true),b=config(nullptr,nullptr,false);
    mkxp_applySessionConfig(&a);auto retainedA=mkxp_copyRuntimeSessionOptions();
    CHECK(equal(retainedA,"pokemon_realidea","bsinc24",true));
    CHECK(initialLogicalScreenWidth()==512&&initialLogicalScreenHeight()==384);
    CHECK(fixtureLimiter());auto audioA=fixtureAudio();CHECK(audioA.diagnostics&&audioA.resampler=="bsinc24");
    mkxp_net::refreshNetworkPolicyFromEnvironment();CHECK(sCertifiedOfflineNetworkPolicy.load());
    auto attestationA=fixtureAttestation(retainedA);CHECK(attestationA.certifiedProfileIdentifier=="pokemon_realidea"&&attestationA.networkPolicy==1&&attestationA.audioOutputLimiter=="1"&&attestationA.audioEffectResampler=="bsinc24"&&attestationA.audioDiagnostics=="1");
    mkxp_applySessionConfig(&b);CHECK(equal(mkxp_copyRuntimeSessionOptions(),"","default",false));
    CHECK(equal(retainedA,"pokemon_realidea","bsinc24",true));CHECK(equal(retainedLong,longProfile.c_str(),longResampler.c_str(),true));
    CHECK(initialLogicalScreenWidth()==640&&initialLogicalScreenHeight()==480&&!fixtureLimiter());
    auto audioB=fixtureAudio();CHECK(!audioB.diagnostics&&audioB.resampler=="default");
    mkxp_net::refreshNetworkPolicyFromEnvironment();CHECK(!sCertifiedOfflineNetworkPolicy.load());
    auto attestationRetained=fixtureAttestation(retainedA);CHECK(attestationRetained.certifiedProfileIdentifier==attestationA.certifiedProfileIdentifier&&attestationRetained.audioEffectResampler=="bsinc24"&&attestationRetained.audioDiagnostics=="1"&&attestationRetained.networkPolicy==1);
    auto empty=config("","",false);mkxp_applySessionConfig(&empty);CHECK(equal(mkxp_copyRuntimeSessionOptions(),"","",false));
    mkxp_applySessionConfig(&a);CHECK(equal(mkxp_copyRuntimeSessionOptions(),"pokemon_realidea","bsinc24",true));
#if defined(RPGMR_DYNAMIC_SESSION)
    CHECK(host0());
    std::thread hostWriter([]{for(int i=1;i<5;++i)if(setenv(keys[i],"HOST1",1))_exit(126);if(unsetenv(keys[0]))_exit(126);});hostWriter.join();
    CHECK(host1());CHECK(equal(mkxp_copyRuntimeSessionOptions(),"pokemon_realidea","bsinc24",true));
    CHECK(initialLogicalScreenWidth()==512&&initialLogicalScreenHeight()==384&&fixtureLimiter());
    auto audioHostMutated=fixtureAudio();CHECK(audioHostMutated.diagnostics&&audioHostMutated.resampler=="bsinc24");
    mkxp_net::refreshNetworkPolicyFromEnvironment();CHECK(sCertifiedOfflineNetworkPolicy.load());
#endif
    std::mutex barrier;std::condition_variable cv;int ready=0;bool go=false;
    std::atomic<int> bad{0};std::atomic<unsigned> reads{0};
    std::vector<std::thread> readers;
    for(int i=0;i<2;++i)readers.emplace_back([&]{
        {std::unique_lock<std::mutex> lock(barrier);++ready;cv.notify_all();cv.wait(lock,[&]{return go;});}
        for(int n=0;n<4000;++n){auto snapshot=mkxp_copyRuntimeSessionOptions();if(!tuple(snapshot))++bad;++reads;}
    });
    {std::unique_lock<std::mutex> lock(barrier);cv.wait(lock,[&]{return ready==2;});go=true;cv.notify_all();}
    for(int n=0;n<4000;++n)mkxp_applySessionConfig(n%2?&a:&b);
    for(auto &thread:readers)thread.join();CHECK(bad==0&&reads==8000);
#if defined(RPGMR_DYNAMIC_SESSION)
    CHECK(host1());
#else
    mkxp_applySessionConfig(&a);
    CHECK(!strcmp(getenv(keys[0]),"pokemon_realidea")&&!strcmp(getenv(keys[1]),"certified_offline")&&!strcmp(getenv(keys[2]),"1")&&!strcmp(getenv(keys[3]),"bsinc24")&&!strcmp(getenv(keys[4]),"1"));
    mkxp_applySessionConfig(&b);
    CHECK(!strcmp(getenv(keys[0]),"")&&!strcmp(getenv(keys[1]),"default")&&!strcmp(getenv(keys[2]),"0")&&!strcmp(getenv(keys[3]),"default")&&!strcmp(getenv(keys[4]),"0"));
#endif
    std::cout<<"OWNED_OPTIONS PASS checks="<<checks<<" concurrentReads="<<reads<<"\n";return 0;
}
