// Real extracted bridge/Graphics methods and the actual Disposable header.
// SharedState/GL context interfaces below are explicit test-only stubs.
#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <functional>
#include <mutex>
#include <stdexcept>
#include <string>
#include <thread>

static void require(bool value, const char *message) {
    if (!value) { std::fprintf(stderr, "FAIL %s\n", message); std::abort(); }
}
static int gpuAcknowledgements;
static void mkxp_reportGPUQuiesced() { ++gpuAcknowledgements; }
static void capturePausedFrameIfRequested();
#include "source-extracted-admission.inc"
// The pause menu's readback hook runs inside a real drain only: never while a
// disposal owns the GL context, and always before the quiescence report.
static int pausedFrameCaptures;
static int acknowledgementsAtCapture = -1;
static void capturePausedFrameIfRequested() {
    require(s_resourceDisposalDepth == 0, "paused-frame readback never runs during disposal");
    ++pausedFrameCaptures;
    acknowledgementsAtCapture = gpuAcknowledgements;
}

class Disposable;
struct ContextStub {
    int lockDepth = 0;
    bool failNextLock = false;
    void setLock() {
        if (failNextLock) { failNextLock = false; throw std::runtime_error("injected context lock failure"); }
        ++lockDepth;
    }
    void releaseLock() { require(lockDepth > 0, "matching GL stub unlock"); --lockDepth; }
};
class Graphics {
    ContextStub *p;
    friend class Disposable;
    void lockForDisposal();
    void unlockForDisposal();
public:
    int registrations = 0;
    explicit Graphics(ContextStub &context) : p(&context) {}
    void addDisposable(Disposable *) { ++registrations; }
    void remDisposable(Disposable *) { --registrations; }
};
class SharedState {
    Graphics &value;
public:
    static SharedState *instance;
    explicit SharedState(Graphics &graphics) : value(graphics) {}
    Graphics &graphics() { return value; }
};
SharedState *SharedState::instance;
#define SHAREDSTATE_H
#define GRAPHICS_H
#define shState SharedState::instance
#include "disposable.h"
#include "source-extracted-graphics.inc"

struct Resource final : Disposable {
    int &releases;
    bool failRelease = false;
    std::function<void()> beforeRelease;
    explicit Resource(int &count) : releases(count) {}
    ~Resource() override { dispose(); } // same pattern as Viewport destructor
    void releaseResources() override {
        require(s_resourceDisposalDepth > 0, "resource cleanup has disposal ownership");
        require(mkxp_isPresentationOperationActiveOnCurrentThread(), "disposal recognized as active GL operation");
        require(!mkxp_beginPresentation(), "disposal cannot submit nested frame");
        if (beforeRelease) beforeRelease();
        if (failRelease) throw std::runtime_error("injected resource failure");
        ++releases;
    }
    const char *klassName() const override { return "SyntheticResource"; }
};
static void closeGate() {
    s_presentationSuspendRequested.store(true);
    s_presentationSuspended.store(true);
}
static void reopenGate() {
    s_presentationSuspendRequested.store(false);
    s_presentationSuspended.store(false);
    s_surfaceMutationRequested.store(false);
}
static void balanced(ContextStub &context) {
    require(s_resourceDisposalDepth == 0 && s_presentationDepth == 0 && context.lockDepth == 0,
            "resource, presentation and GL stub depths restored");
    require(!mkxp_isPresentationOperationActiveOnCurrentThread(), "no operation leaked");
    std::thread other([] {
        require(s_presentationMutex.try_lock(), "mutex available to another thread after cleanup");
        s_presentationMutex.unlock();
    });
    other.join();
}

static void closedDestruction(ContextStub &context) {
    closeGate(); s_presentationDrainRequested = 1;
    int aCount = 0, bCount = 0, callbacks = 0;
    auto *a = new Resource(aCount); auto *b = new Resource(bCount);
    a->beforeRelease = [&] {
        require(s_resourceDisposalDepth == 1, "outer disposal depth1");
        b->dispose();
        require(s_resourceDisposalDepth == 1, "recursive child restores parent depth");
    };
    b->beforeRelease = [&] { require(s_resourceDisposalDepth == 2, "recursive disposal depth2"); };
    auto connection = a->wasDisposed.connect([&] {
        ++callbacks;
        require(!mkxp_beginPresentation(), "native disposal signal cannot present");
        mkxp_servicePresentationDrain();
        require(s_presentationDrainCompleted == 0 && gpuAcknowledgements == 0, "GPU drain deferred while disposing");
        require(pausedFrameCaptures == 0, "paused-frame readback deferred while disposing");
    });
    delete a; delete b; // no explicit disposal of the outer live object
    require(aCount == 1 && bCount == 1 && callbacks == 1, "closed destructor cleans recursive resources exactly once");
    balanced(context);
    require(!mkxp_beginPresentation(), "cleanup did not reopen sealed gate");
    mkxp_servicePresentationDrain();
    require(s_presentationDrainCompleted == 1 && gpuAcknowledgements == 1, "drain acknowledged only after cleanup");
    require(pausedFrameCaptures == 1 && acknowledgementsAtCapture == 0,
            "paused-frame readback ran once, before the GPU acknowledgement");
    reopenGate(); require(mkxp_beginPresentation(), "normal frame allowed after explicit reopen");
    mkxp_endPresentation(); balanced(context);
}

static void surfaceExclusion(ContextStub &context) {
    closeGate(); int count = 0;
    std::mutex handshake; std::condition_variable cv; bool checked = false;
    std::atomic<bool> acquired{false}; std::thread surface;
    Resource resource(count);
    resource.beforeRelease = [&] {
        surface = std::thread([&] {
            require(!mkxp_beginPresentation(), "another thread cannot present through sealed gate");
            require(!mkxp_isPresentationOperationActiveOnCurrentThread(), "resource depth is thread-local");
            require(!s_presentationMutex.try_lock(), "same surface mutex blocks during resource cleanup");
            { std::lock_guard<std::mutex> lock(handshake); checked = true; } cv.notify_one();
            std::lock_guard<std::recursive_timed_mutex> surfacePermit(s_presentationMutex);
            acquired.store(true);
        });
        { std::unique_lock<std::mutex> lock(handshake); cv.wait(lock, [&] { return checked; }); }
        require(!acquired.load(), "surface cannot mutate until disposal ends");
    };
    resource.dispose(); surface.join(); require(acquired.load() && count == 1, "surface proceeds after unlock");
    balanced(context);
}

static void exceptionBalance(ContextStub &context) {
    closeGate(); int count = 0; Resource resource(count);
    context.failNextLock = true;
    try { resource.dispose(); require(false, "context failure must propagate"); }
    catch (const std::runtime_error &) {}
    require(!resource.isDisposed(), "failed context lock did not dispose object"); balanced(context);
    resource.failRelease = true;
    try { resource.dispose(); require(false, "release failure must propagate"); }
    catch (const std::runtime_error &) {}
    require(!resource.isDisposed() && count == 0, "failed resource cleanup remains retryable"); balanced(context);
    resource.failRelease = false;
    auto connection = resource.wasDisposed.connect([] { throw std::runtime_error("injected native signal failure"); });
    try { resource.dispose(); require(false, "signal failure must propagate"); }
    catch (const std::runtime_error &) {}
    require(resource.isDisposed() && count == 1, "resource release once despite signal exception"); balanced(context);
    resource.dispose(); require(count == 1, "idempotent dispose after signal exception");
}

static void frameAndDisposal(ContextStub &context) {
    reopenGate(); require(mkxp_beginPresentation(), "normal frame begins");
    require(mkxp_beginPresentation(), "existing frame permits nested helper"); mkxp_endPresentation();
    int count = 0; Resource resource(count);
    resource.beforeRelease = [] {
        require(s_presentationDepth == 1 && s_resourceDisposalDepth == 1, "separate frame and disposal ownership");
        require(!mkxp_beginPresentation(), "frame ownership does not override disposal prohibition");
    };
    resource.dispose();
    require(s_presentationDepth == 1 && s_resourceDisposalDepth == 0, "disposal leaves original frame intact");
    require(mkxp_beginPresentation(), "nested frame helper works after disposal returns");
    mkxp_endPresentation(); mkxp_endPresentation(); balanced(context);
}

int main(int argc, char **argv) {
    require(argc == 2, "one case argument"); ContextStub context; Graphics graphics(context);
    SharedState state(graphics); SharedState::instance = &state;
    std::string name(argv[1]);
    if (name == "closed-recursive-destructor-drain") closedDestruction(context);
    else if (name == "surface-exclusion") surfaceExclusion(context);
    else if (name == "exception-balance") exceptionBalance(context);
    else if (name == "frame-disposal-separation") frameAndDisposal(context);
    else require(false, "unknown case");
    require(graphics.registrations == 0, "all synthetic resources unregistered");
    balanced(context); std::printf("PASS %s\n", argv[1]);
}
