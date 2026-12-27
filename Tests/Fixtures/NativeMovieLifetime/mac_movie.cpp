// Behaviour tests for the movie player of the Mac engine. The runner
// (Scripts/ios-engine/test-mac-movie.py) extracts AudioQueue, Movie and
// MovieOpenHandler unchanged from display/graphics.cpp into mac_movie.inc;
// SDL, OpenAL, the decoder and the renderer are the small stubs below.
#include <atomic>
#include <chrono>
#include <climits>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <iostream>
#include <pthread.h>
#include <set>
#include <string>
#include <thread>
#include <vector>
#define CHECK(x) do { if (!(x)) { std::cerr << "line " << __LINE__ << ": " << #x << "\n"; std::_Exit(1); } } while (0)

typedef unsigned Uint32;
typedef unsigned ALuint;
typedef int ALint;
typedef short ALshort;

// SDL: files are byte strings, time only moves with SDL_Delay.
struct SDL_RWops { const char *data = nullptr; size_t size = 0, position = 0; int closes = 0; };
struct SDL_mutex { pthread_mutex_t native; };
struct SDL_Thread { pthread_t native; };
#define RW_SEEK_SET 0
static size_t SDL_RWread(SDL_RWops *ops, void *out, size_t size, size_t count)
{
    const size_t bytes = std::min(size * count, ops->size - ops->position);
    if (bytes) std::memcpy(out, ops->data + ops->position, bytes);
    ops->position += bytes;
    return bytes / size;
}
static long SDL_RWseek(SDL_RWops *ops, long offset, int) { return (long) (ops->position = (size_t) offset); }
static int SDL_RWclose(SDL_RWops *ops) { CHECK(++ops->closes == 1); return 0; }
static Uint32 ticks;
static Uint32 SDL_GetTicks() { return ticks; }
static void SDL_Delay(unsigned ms) { ticks += ms; }

// Nothing the audio thread uses may be released before the thread is joined.
static std::atomic<bool> workerRunning{false}, joinEntered{false};
static void released() { CHECK(!workerRunning); }
static unsigned mutexes, sources, buffers, decoders, bitmaps;
static SDL_mutex *SDL_CreateMutex() { SDL_mutex *m = new SDL_mutex; CHECK(!pthread_mutex_init(&m->native, nullptr)); mutexes++; return m; }
static void SDL_LockMutex(SDL_mutex *m) { CHECK(!pthread_mutex_lock(&m->native)); }
static void SDL_UnlockMutex(SDL_mutex *m) { CHECK(!pthread_mutex_unlock(&m->native)); }
static void SDL_DestroyMutex(SDL_mutex *m) { released(); CHECK(!pthread_mutex_destroy(&m->native)); mutexes--; delete m; }
static void SDL_WaitThread(SDL_Thread *t, int *) { joinEntered = true; CHECK(!pthread_join(t->native, nullptr)); workerRunning = false; delete t; }

struct AtomicFlag {
    std::atomic<bool> value{false};
    void set() { value = true; }
    void clear() { value = false; }
    operator bool() const { return value; }
};
static void *idleWorker(void *) { return nullptr; }
template<class C, void (C::*)()>
SDL_Thread *createSDLThread(C *, const std::string &)
{
    SDL_Thread *t = new SDL_Thread;
    CHECK(!pthread_create(&t->native, nullptr, idleWorker, nullptr));
    return t;
}

// OpenAL
enum { AL_GAIN, AL_FORMAT_MONO16, AL_FORMAT_STEREO16, AL_SOURCE_STATE, AL_PLAYING, AL_BUFFERS_PROCESSED };
static void alGenSources(int n, ALuint *ids) { *ids = 7; sources += n; }
static void alGenBuffers(int n, ALuint *ids) { for (int i = 0; i < n; i++) ids[i] = 20 + i; buffers += n; }
static void alDeleteSources(int n, ALuint *ids) { released(); CHECK(*ids == 7); sources -= n; }
static void alDeleteBuffers(int n, ALuint *ids) { released(); CHECK(*ids == 20); buffers -= n; }
static void alSourceStop(ALuint) { released(); }
static void alSourcef(ALuint, int, float) {}
static void alBufferData(ALuint, int, const void *, size_t, int) {}
static void alSourceQueueBuffers(ALuint, int, const ALuint *) {}
static void alSourceUnqueueBuffers(ALuint, int, ALuint *) {}
static void alGetSourcei(ALuint, int, ALint *value) { *value = AL_PLAYING; }
static void alSourcePlay(ALuint) {}

// Decoder: what it has parsed, decoded and whether its thread has ended.
#include "theoraplay.h"
struct THEORAPLAY_Decoder { THEORAPLAY_Io *io; };
static struct { bool prepared = true, video = true, audio = true, running = true, error = false; } stream;
static std::deque<const THEORAPLAY_AudioPacket *> packets;
static std::deque<const THEORAPLAY_VideoFrame *> frames;
static std::set<const void *> live;
static const THEORAPLAY_AudioPacket *packet(unsigned ms)
{
    THEORAPLAY_AudioPacket *p = (THEORAPLAY_AudioPacket *) calloc(1, sizeof(*p));
    p->playms = ms; p->channels = 1; p->freq = 8000; p->frames = 1;
    p->samples = (float *) calloc(1, sizeof(float));
    live.insert(p);
    return p;
}
static const THEORAPLAY_VideoFrame *frame()
{
    THEORAPLAY_VideoFrame *f = (THEORAPLAY_VideoFrame *) calloc(1, sizeof(*f));
    f->width = f->height = 2;
    live.insert(f);
    return f;
}
extern "C" {
THEORAPLAY_Decoder *THEORAPLAY_startDecode(THEORAPLAY_Io *io, unsigned, THEORAPLAY_VideoFormat) { decoders++; return new THEORAPLAY_Decoder{io}; }
void THEORAPLAY_freeAudio(const THEORAPLAY_AudioPacket *p) { released(); CHECK(live.erase(p) == 1); free(p->samples); free((void *) p); }
void THEORAPLAY_freeVideo(const THEORAPLAY_VideoFrame *f) { CHECK(live.erase(f) == 1); free((void *) f); }
void THEORAPLAY_stopDecode(THEORAPLAY_Decoder *d)
{
    CHECK(decoders == 1); decoders--;
    d->io->close(d->io); delete d;
    for (; !packets.empty(); packets.pop_front()) THEORAPLAY_freeAudio(packets.front());
    for (; !frames.empty(); frames.pop_front()) THEORAPLAY_freeVideo(frames.front());
}
int THEORAPLAY_isDecoding(THEORAPLAY_Decoder *) { return stream.running || !packets.empty() || !frames.empty(); }
int THEORAPLAY_decodingError(THEORAPLAY_Decoder *) { return stream.error; }
int THEORAPLAY_isInitialized(THEORAPLAY_Decoder *) { return stream.prepared; }
int THEORAPLAY_hasVideoStream(THEORAPLAY_Decoder *) { return stream.video; }
int THEORAPLAY_hasAudioStream(THEORAPLAY_Decoder *) { return stream.audio; }
unsigned THEORAPLAY_availableVideo(THEORAPLAY_Decoder *) { return (unsigned) frames.size(); }
const THEORAPLAY_AudioPacket *THEORAPLAY_getAudio(THEORAPLAY_Decoder *) { if (packets.empty()) return nullptr; auto *p = packets.front(); packets.pop_front(); return p; }
const THEORAPLAY_VideoFrame *THEORAPLAY_getVideo(THEORAPLAY_Decoder *) { if (frames.empty()) return nullptr; auto *f = frames.front(); frames.pop_front(); return f; }
}

// Renderer, input and shared state
struct Bitmap { Bitmap(unsigned, unsigned, bool) { bitmaps++; } ~Bitmap() { bitmaps--; } void replaceRaw(const void *, size_t) {} };
struct Input { enum { C, B }; void update() {} bool isTriggered(int) { return false; } };
struct Graphics { bool stopping = false; bool updateMovieInput(void *) { return stopping; } void update(bool) {} };
struct SharedState { Graphics g; Input i; Graphics &graphics() { return g; } Input &input() { return i; } };
static SharedState state;
static SharedState *shState = &state;
struct Debug { template<class T> Debug &operator<<(const T &) { return *this; } };
struct FileSystem { struct OpenHandler { virtual ~OpenHandler() {} virtual bool tryRead(SDL_RWops &, const char *) = 0; }; };

#include "mac_movie.inc"

static void openAudio(Movie *movie, unsigned count)
{
    movie->hasAudio = true;
    movie->audioMutex = SDL_CreateMutex();
    alGenSources(1, &movie->audioSource);
    alGenBuffers(STREAM_BUFS, movie->alBuffers);
    // startAudio() begins with an empty queue too.
    movie->audioQueueHead = movie->audioQueueTail = nullptr;
    for (unsigned i = 0; i < count; i++) movie->queueAudioPacket(packet(i));
}
static void skipWithQueued(unsigned count)
{
    Movie *movie = new Movie(true);
    openAudio(movie, count);
    delete movie;
}

static std::atomic<bool> workerReady{false}, workerRelease{false};
static void *busyWorker(void *argument)
{
    Movie *movie = (Movie *) argument;
    SDL_LockMutex(movie->audioMutex);
    workerReady = true;
    while (!workerRelease) std::this_thread::yield();
    CHECK(movie->audioThreadTermReq && movie->audioQueueHead && live.count(movie->audioQueueHead->audio));
    SDL_UnlockMutex(movie->audioMutex);
    return nullptr;
}
static void skipWhileAudioRuns()
{
    Movie *movie = new Movie(true);
    openAudio(movie, 3);
    movie->audioThread = new SDL_Thread;
    workerRunning = true;
    CHECK(!pthread_create(&movie->audioThread->native, nullptr, busyWorker, movie));
    while (!workerReady) std::this_thread::yield();
    std::thread owner([movie] { delete movie; });
    while (!joinEntered) std::this_thread::yield();
    workerRelease = true;
    owner.join();
}
static void refusedAfter(Uint32 longest)
{
    Movie *movie = new Movie(false);
    CHECK(!movie->preparePlayback());
    CHECK(ticks <= longest);
    delete movie;
}
static bool accepts(const char *bytes, size_t size)
{
    SDL_RWops file, target;
    file.data = bytes; file.size = size;
    MovieOpenHandler handler(target);
    const bool accepted = static_cast<FileSystem::OpenHandler &>(handler).tryRead(file, "ogv");
    CHECK(accepted ? (target.data == bytes && target.position == 0 && !file.closes) : file.closes == 1);
    return accepted;
}

int main(int argc, char **argv)
{
    CHECK(argc == 2);
    const std::string name = argv[1];
    if (name == "skip-with-one-queued-packet") skipWithQueued(1);
    else if (name == "skip-with-many-queued-packets") skipWithQueued(7);
    else if (name == "skip-while-audio-thread-runs") skipWhileAudioRuns();
    else if (name == "audio-only-file") { stream.video = false; packets.push_back(packet(0)); refusedAfter(100); }
    else if (name == "damaged-header") { stream.prepared = stream.running = false; stream.error = true; refusedAfter(100); }
    else if (name == "decoder-never-ready") { stream.prepared = false; refusedAfter(10000); }
    else if (name == "header-without-frames") { stream.running = false; stream.audio = false; refusedAfter(100); }
    else if (name == "closing-the-game-while-loading") { stream.prepared = false; state.g.stopping = true; refusedAfter(100); }
    else if (name == "only-ogg-contents-are-opened") {
        CHECK(accepts("OggS\0\2 rest", 11));
        CHECK(!accepts("\0\0\0\x20" "ftypisom", 12));
        CHECK(!accepts("RIFF....AVI ", 12));
        CHECK(!accepts("Og", 2));
        CHECK(!accepts("", 0));
    }
    else if (name == "every-audio-packet-is-played") {
        frames.push_back(frame());
        for (unsigned i = 0; i < 3; i++) packets.push_back(packet(i * 1000));
        Movie *movie = new Movie(false);
        CHECK(movie->preparePlayback() && movie->audio && movie->audio->playms == 0);
        CHECK(movie->startAudio(1));
        unsigned queued = 0;
        for (volatile AudioQueue *item = movie->audioQueueHead; item; item = item->next)
            CHECK(item->audio->playms == 1000 * queued++);
        CHECK(queued == 3);
        delete movie;
    }
    else CHECK(!"unknown case");
    CHECK(live.empty() && !mutexes && !sources && !buffers && !decoders && !bitmaps);
    std::cout << "PASS\n";
    return 0;
}
