// Exact Movie header/methods are generated from production by the runner.
// SDL/OpenAL/Theora/Bitmap boundaries below are explicit test stubs. No video.
#include <atomic>
#include <climits>
#include <condition_variable>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <iostream>
#include <map>
#include <mutex>
#include <pthread.h>
#include <string>
#include <thread>
#include <vector>
#define CHECK(x) do { if (!(x)) { std::cerr << "FAIL line=" << __LINE__ << " expression=" << #x << "\n"; std::exit(1); } } while (0)
typedef unsigned Uint32;
typedef unsigned ALuint;
typedef int ALint;
typedef short ALshort;
struct SDL_RWops { int closes=0; };
struct SDL_mutex { pthread_mutex_t native; };
struct SDL_Thread { pthread_t native; };
struct SDL_atomic_t { std::atomic<int> value{0}; };
static int SDL_AtomicSet(SDL_atomic_t *p,int value) { return p->value.exchange(value); }
static int SDL_AtomicGet(SDL_atomic_t *p) { return p->value.load(); }
static int SDL_RWclose(SDL_RWops *p) { CHECK(++p->closes==1);return 0; }
static size_t SDL_RWread(SDL_RWops *,void *,size_t,size_t) { return 0; }
static Uint32 ticks;
static Uint32 SDL_GetTicks() { return ticks; }
static void SDL_Delay(unsigned duration) { ticks+=duration; }
static bool failMutex, failThread, createFail, streamVideo=true, streamAudio=true, failNextQueueAllocation;
static void (*afterQueueUnlock)();
static unsigned decodingLimit, decodingCalls;
static void *fixtureMalloc(size_t size) { if(failNextQueueAllocation){failNextQueueAllocation=false;return nullptr;}return std::malloc(size); }
static std::atomic<bool> joinRequired{false},joined{false},joinEntered{false};
static std::atomic<unsigned> mutexDeletes{0},sourceDeletes{0},bufferDeletes{0},audioDeletes{0},videoDeletes{0},bitmapDeletes{0},decoderStops{0};
static void resourceBoundary() { CHECK(!joinRequired.load() || joined.load()); }
static SDL_mutex *SDL_CreateMutex() { if(failMutex)return nullptr;SDL_mutex *p=new SDL_mutex;CHECK(!pthread_mutex_init(&p->native,nullptr));return p; }
static int SDL_LockMutex(SDL_mutex *p) { CHECK(p);return pthread_mutex_lock(&p->native); }
static int SDL_UnlockMutex(SDL_mutex *p) { CHECK(p);int result=pthread_mutex_unlock(&p->native);if(afterQueueUnlock)afterQueueUnlock();return result; }
static void SDL_DestroyMutex(SDL_mutex *p) { resourceBoundary();CHECK(p && !pthread_mutex_destroy(&p->native));mutexDeletes++;delete p; }
// Success stub creates a real idle pthread, not an audio/decoder worker.
static void *idleSDLWorker(void *) { return nullptr; }
static SDL_Thread *SDL_CreateThread(int (*)(void *),const char *,void *) { if(failThread)return nullptr;auto *p=new SDL_Thread;CHECK(!pthread_create(&p->native,nullptr,idleSDLWorker,nullptr));return p; }
static void SDL_WaitThread(SDL_Thread *thread,int *) { joinEntered=true;CHECK(!pthread_join(thread->native,nullptr));joined=true;delete thread; }
static const int AL_GAIN=1,AL_FORMAT_MONO16=2,AL_FORMAT_STEREO16=3,AL_SOURCE_STATE=4,AL_PLAYING=5,AL_BUFFERS_PROCESSED=6;
static void alGenSources(int n,ALuint *p) { CHECK(n==1);*p=100; }
static void alGenBuffers(int n,ALuint *p) { for(int i=0;i<n;i++)p[i]=200+i; }
static void alSourcef(ALuint,int,float) {}
static void alSourceStop(ALuint) { resourceBoundary(); }
static void alDeleteSources(int n,ALuint *p) { resourceBoundary();CHECK(n==1 && *p==100);sourceDeletes++; }
static void alDeleteBuffers(int n,ALuint *p) { resourceBoundary();CHECK(n==1 && *p);bufferDeletes++; }
static void alBufferData(ALuint,int,const void *,size_t,int) {}
static void alSourceQueueBuffers(ALuint,int,const ALuint *) {}
static void alGetSourcei(ALuint,int,ALint *p) { *p=AL_PLAYING; }
static void alSourcePlay(ALuint) {}
static void alSourceUnqueueBuffers(ALuint,int,ALuint *) {}
#include "theoraplay/theoraplay.h"
struct THEORAPLAY_Decoder { THEORAPLAY_Io *io; };
static std::deque<const THEORAPLAY_AudioPacket *> packets;
static std::deque<const THEORAPLAY_VideoFrame *> videos;
static unsigned getAudioCalls;
static std::map<const THEORAPLAY_AudioPacket *,unsigned> audioIDs;
static unsigned packetID(const THEORAPLAY_AudioPacket *p) { auto it=audioIDs.find(p);CHECK(it!=audioIDs.end());return it->second; }
static THEORAPLAY_AudioPacket *packet(unsigned id,unsigned ms=0) {
    auto *p=static_cast<THEORAPLAY_AudioPacket *>(calloc(1,sizeof(THEORAPLAY_AudioPacket)));CHECK(p);p->frames=1;p->channels=1;p->freq=44100;p->playms=ms;p->samples=static_cast<float *>(calloc(1,sizeof(float)));CHECK(p->samples);audioIDs[p]=id;return p;
}
static THEORAPLAY_VideoFrame *frame() { auto *p=static_cast<THEORAPLAY_VideoFrame *>(calloc(1,sizeof(THEORAPLAY_VideoFrame)));CHECK(p);p->width=2;p->height=2;return p; }
extern "C" THEORAPLAY_Decoder *THEORAPLAY_startDecode(THEORAPLAY_Io *io,unsigned,THEORAPLAY_VideoFormat) {
    if(createFail){io->close(io);return nullptr;}return new THEORAPLAY_Decoder{io};
}
extern "C" void THEORAPLAY_stopDecode(THEORAPLAY_Decoder *p) {
    resourceBoundary();CHECK(p);decoderStops++;p->io->close(p->io);delete p;
    while(!packets.empty()){THEORAPLAY_freeAudio(packets.front());packets.pop_front();}
    while(!videos.empty()){THEORAPLAY_freeVideo(videos.front());videos.pop_front();}
}
extern "C" int THEORAPLAY_isDecoding(THEORAPLAY_Decoder *p) { CHECK(p);return decodingCalls++<decodingLimit; }
extern "C" int THEORAPLAY_isInitialized(THEORAPLAY_Decoder *) { return 1; }
extern "C" int THEORAPLAY_hasAudioStream(THEORAPLAY_Decoder *) { return streamAudio; }
extern "C" int THEORAPLAY_hasVideoStream(THEORAPLAY_Decoder *) { return streamVideo; }
extern "C" unsigned THEORAPLAY_availableVideo(THEORAPLAY_Decoder *) { return videos.size(); }
extern "C" const THEORAPLAY_AudioPacket *THEORAPLAY_getAudio(THEORAPLAY_Decoder *decoder) { CHECK(decoder);getAudioCalls++;if(packets.empty())return nullptr;auto *p=packets.front();packets.pop_front();return p; }
extern "C" const THEORAPLAY_VideoFrame *THEORAPLAY_getVideo(THEORAPLAY_Decoder *) { if(videos.empty())return nullptr;auto *p=videos.front();videos.pop_front();return p; }
extern "C" void THEORAPLAY_freeAudio(const THEORAPLAY_AudioPacket *p) { resourceBoundary();CHECK(p && audioIDs.count(p)==1);audioIDs.erase(p);audioDeletes++;free(p->samples);free(const_cast<THEORAPLAY_AudioPacket *>(p)); }
extern "C" void THEORAPLAY_freeVideo(const THEORAPLAY_VideoFrame *p) { resourceBoundary();CHECK(p);videoDeletes++;free(p->pixels);free(const_cast<THEORAPLAY_VideoFrame *>(p)); }
class Bitmap { public:Bitmap(unsigned,unsigned,bool){}void replaceRaw(const void *,size_t){}~Bitmap(){resourceBoundary();bitmapDeletes++;} };
struct Input { enum { C=1,B=2 };void update(){}bool isTriggered(int){return false;} };
struct GraphicsStub { bool updateMovieInput(void *) { return false; }void update(bool){} };
struct StateStub { GraphicsStub graphicsStub;Input inputStub;GraphicsStub &graphics(){return graphicsStub;}Input &input(){return inputStub;} };
static StateStub *shState=nullptr;
struct DebugStub { template<class T>DebugStub &operator<<(const T &){return *this;} };
static DebugStub Debug(){return {};}
// Test-only access, without rewriting the real Movie declaration or fields.
#define private public
#include "movie.h"
#undef private
#define malloc fixtureMalloc
#include "source-extracted-movie.inc"
#undef malloc

static void queue(Movie *m,unsigned n) { for(unsigned i=1;i<=n;i++)m->queueAudioPacket(packet(i)); }
static void initResources(Movie *m) { m->audioMutex=SDL_CreateMutex();CHECK(m->audioMutex);alGenSources(1,&m->audioSource);alGenBuffers(STREAM_BUFS,m->alBuffers); }
struct WorkerGate { std::mutex mutex;std::condition_variable condition;bool started=false,release=false;Movie *movie; };
static void *worker(void *p) {
    auto *g=static_cast<WorkerGate *>(p);CHECK(!SDL_LockMutex(g->movie->audioMutex));
    {std::unique_lock<std::mutex> lock(g->mutex);g->started=true;g->condition.notify_all();g->condition.wait(lock,[g]{return g->release;});}
    CHECK(g->movie->audioThreadTermReq);CHECK(g->movie->audioQueueHead && packetID(g->movie->audioQueueHead->audio)>0);CHECK(g->movie->audioSource==100);CHECK(!mutexDeletes && !sourceDeletes && !bufferDeletes && !audioDeletes);
    CHECK(!SDL_UnlockMutex(g->movie->audioMutex));return nullptr;
}
static Movie *instantConsumerMovie;
static std::vector<unsigned> transferredIDs;
// Deterministic boundary hook: worker may retire a packet immediately after
// queueAudioPacket unlocks. The queue manipulation here is a consumer stub,
// never a replacement for the exact producer/destructor methods.
static void consumeImmediately() {
    auto *m=instantConsumerMovie;CHECK(m && m->audioQueueHead);
    volatile AudioQueue *node=m->audioQueueHead;CHECK(!node->next);
    const THEORAPLAY_AudioPacket *audio=node->audio;transferredIDs.push_back(packetID(audio));
    m->audioQueueHead=nullptr;m->audioQueueTail=nullptr;THEORAPLAY_freeAudio(audio);std::free(const_cast<AudioQueue *>(node));
}
static void bufferRetiredPacket(bool failAllocation) {
    auto *m=new Movie(false);initResources(m);
    auto *io=static_cast<THEORAPLAY_Io *>(calloc(1,sizeof(THEORAPLAY_Io)));CHECK(io);io->userdata=&m->srcOps;io->close=closeMovie;m->decoder=new THEORAPLAY_Decoder{io};
    packets.push_back(packet(1,3000));packets.push_back(packet(2,4000));
    if(failAllocation)failNextQueueAllocation=true;else{instantConsumerMovie=m;afterQueueUnlock=consumeImmediately;}
    m->bufferMovieAudio(m->decoder,0);afterQueueUnlock=nullptr;
    CHECK(!failNextQueueAllocation && getAudioCalls==1 && audioDeletes==1 && audioIDs.size()==1);
    CHECK(!m->audioQueueHead && !m->audioQueueTail && packets.size()==1 && packetID(packets.front())==2);
    if(!failAllocation)CHECK(transferredIDs==std::vector<unsigned>{1});
    delete m;CHECK(audioDeletes==2 && audioIDs.empty() && decoderStops==1);
}
static void playAllPackets() {
    StateStub state;shState=&state;decodingLimit=3;
    packets.push_back(packet(1));for(unsigned i=2;i<=5;i++)packets.push_back(packet(i,(i+1)*1000));videos.push_back(frame());
    auto *m=new Movie(false);CHECK(m->preparePlayback());CHECK(packetID(m->audio)==1);m->play(1);
    CHECK(decodingCalls==4 && packets.empty() && !m->audio && m->audioThread);
    std::vector<unsigned> ids;for(volatile AudioQueue *node=m->audioQueueHead;node;node=node->next)ids.push_back(packetID(node->audio));
    CHECK(ids==std::vector<unsigned>({1,2,3,4,5}));CHECK(!audioDeletes);
    delete m;shState=nullptr;CHECK(joined && audioDeletes==5 && audioIDs.empty() && decoderStops==1 && videoDeletes==1 && bitmapDeletes==1);
}
static void blockedDestructor() {
    auto *m=new Movie(false);initResources(m);queue(m,3);WorkerGate g;g.movie=m;
    m->audioThread=new SDL_Thread;CHECK(!pthread_create(&m->audioThread->native,nullptr,worker,&g));joinRequired=true;
    {std::unique_lock<std::mutex> lock(g.mutex);CHECK(g.condition.wait_for(lock,std::chrono::seconds(3),[&g]{return g.started;}));}
    std::thread destroy([m]{delete m;});
    auto deadline=std::chrono::steady_clock::now()+std::chrono::seconds(3);while(!joinEntered){CHECK(std::chrono::steady_clock::now()<deadline);std::this_thread::yield();}
    CHECK(!joined && !audioDeletes && !mutexDeletes && !sourceDeletes && !bufferDeletes);
    {std::lock_guard<std::mutex> lock(g.mutex);g.release=true;g.condition.notify_all();}
    destroy.join();CHECK(joined && audioDeletes==3 && mutexDeletes==1 && sourceDeletes==1 && bufferDeletes==STREAM_BUFS);CHECK(audioIDs.empty());
}
int main(int argc,char **argv) {
    CHECK(argc==2);std::string name=argv[1];
    if(name=="destructor-empty"){delete new Movie(false);CHECK(!audioDeletes && !mutexDeletes && !bufferDeletes && !decoderStops);}
    else if(name=="destructor-one" || name=="destructor-many") { unsigned n=name=="destructor-one"?1:7;auto *m=new Movie(false);initResources(m);queue(m,n);CHECK(m->audioQueueTail);delete m;CHECK(audioDeletes==n && audioIDs.empty() && mutexDeletes==1 && sourceDeletes==1 && bufferDeletes==STREAM_BUFS); }
    else if(name=="worker-blocked")blockedDestructor();
    else if(name=="decode-start-failure") {createFail=true;auto *m=new Movie(false);CHECK(!m->preparePlayback());CHECK(!m->decoder && m->srcOps.closes==1);delete m;CHECK(!decoderStops);}
    else if(name=="decode-no-video") {streamVideo=false;packets.push_back(packet(1));auto *m=new Movie(false);CHECK(!m->preparePlayback());CHECK(!m->decoder && m->srcOps.closes==1);delete m;CHECK(decoderStops==1 && audioDeletes==1 && audioIDs.empty());}
    else if(name=="first-packet-preserved") {packets.push_back(packet(1));packets.push_back(packet(2,3000));videos.push_back(frame());auto *m=new Movie(false);CHECK(m->preparePlayback());CHECK(m->audio && packetID(m->audio)==1 && getAudioCalls==1);failThread=true;CHECK(!m->startAudio(1));CHECK(!m->audio && m->audioQueueHead && packetID(m->audioQueueHead->audio)==1);CHECK(m->audioQueueTail && packetID(m->audioQueueTail->audio)==2);delete m;CHECK(audioDeletes==2 && audioIDs.empty() && mutexDeletes==1 && decoderStops==1 && videoDeletes==1 && bitmapDeletes==1);}
    else if(name=="audio-mutex-failure") {packets.push_back(packet(1));videos.push_back(frame());auto *m=new Movie(false);CHECK(m->preparePlayback());failMutex=true;CHECK(!m->startAudio(1));CHECK(!m->audioMutex && !m->audioThread && !m->audioQueueHead && m->audio);delete m;CHECK(audioDeletes==1 && !mutexDeletes && sourceDeletes==1 && bufferDeletes==STREAM_BUFS && audioIDs.empty());}
    else if(name=="audio-thread-failure") {packets.push_back(packet(1));videos.push_back(frame());auto *m=new Movie(false);CHECK(m->preparePlayback());failThread=true;CHECK(!m->startAudio(1));CHECK(!m->audioThread && m->audioMutex && m->audioQueueHead && !m->audio);delete m;CHECK(audioDeletes==1 && mutexDeletes==1 && sourceDeletes==1 && bufferDeletes==STREAM_BUFS && audioIDs.empty());}
    else if(name=="buffer-consumed-on-transfer")bufferRetiredPacket(false);
    else if(name=="buffer-allocation-failure")bufferRetiredPacket(true);
    else if(name=="play-complete-packet-order")playAllPackets();
    else CHECK(false);
    CHECK(packets.empty() && videos.empty());std::cout<<"PASS "<<name<<"\n";return 0;
}
