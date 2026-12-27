#include "prelude.h"
#include "production.inc"

static int resetAt=0;
static void resetObserver(int stage) {
    if (stage==resetAt) {
        observer=nullptr;
        fixture_reset_termination_boundary();
        s_gameTextInputIntent.store(true);
        textActive=true;
    }
}
static void begin() {
    fixture_reset_termination_boundary();
    s_gameTextInputIntent.store(true); textActive=true;
}
static void checkReady() {
    require(mkxp_isTerminationReady()==1,"valid termination not ready");
    require(stopCalls==1,"keyboard close count");
    require(stages[2]==1 && stages[3]==1,"teardown stage count");
#if TARGET_OS_IPHONE
    require(quitEvents==0,"iOS queued untagged SDL_QUIT");
#else
    require(quitEvents==1,"desktop SDL_QUIT not preserved");
#endif
}

static std::mutex rendezvous;
static std::condition_variable cv;
static bool entered=false, releaseCallback=false, resetAttempted=false;
static void holdingObserver(int stage) {
    if (stage!=MKXP_TEARDOWN_KEYBOARD_CLOSING) return;
    std::unique_lock<std::mutex> lock(rendezvous);
    entered=true; cv.notify_all();
    cv.wait(lock,[]{return releaseCallback;});
}

int main(int argc, char **argv) {
    try {
        require(argc==2,"case argument required"); std::string mode=argv[1]; begin();
        if (mode=="queued-stale") {
            mkxp_requestTerminate(); require(queued==1,"not queued");
            begin(); drain();
            require(stages[2]==0 && stages[3]==0 && stopCalls==0 && quitEvents==0,
                    "obsolete callback affected new session");
            require(!mkxp_isTerminationReady() && s_gameTextInputIntent.load(),"obsolete readiness/intent");
        } else if (mode=="valid-queued" || mode=="same-session-presentation") {
            mkxp_requestTerminate(); require(queued==1,"not queued");
            require(reinterpret_cast<uintptr_t>(queue[0].context)==s_sessionCallbackEpoch,
                    "opaque ticket is not captured epoch");
            if (mode=="same-session-presentation") (void)mkxp_requestPresentationState(false);
            drain(); checkReady();
        } else if (mode=="main-immediate" || mode=="desktop-immediate") {
            fixtureMain=true; mkxp_requestTerminate(); require(queued==0,"main queued callback"); checkReady();
        } else if (mode=="idempotent") {
            for (int i=0;i<10;++i) mkxp_requestTerminate();
            require(queued==1 && stages[1]==1,"request delivered more than once"); drain(); checkReady();
        } else if (mode=="ready-reset") {
            mkxp_requestTerminate(); drain(); checkReady(); begin();
            require(!mkxp_isTerminationReady() && !s_terminateRequested.load(),"reset retained readiness");
            mkxp_requestTerminate(); require(queued==1,"new session request lost"); drain();
            require(mkxp_isTerminationReady() && stopCalls==2,"new session did not become ready");
        } else if (mode=="reentrant-request" || mode=="reentrant-keyboard" ||
                   mode=="reentrant-stop" || mode=="reentrant-event-stage") {
            resetAt=mode=="reentrant-request"?1:mode=="reentrant-keyboard"?2:
                    mode=="reentrant-stop"?FIXTURE_STOP_TEXT:3;
            observer=resetObserver; mkxp_requestTerminate(); drain();
            require(!mkxp_isTerminationReady() && s_gameTextInputIntent.load(),"reentrant reset overwritten");
            if (resetAt==1) require(!queued && stages[2]==0 && stopCalls==0,"request survived reset observer");
            if (resetAt==2) require(stages[3]==0 && stopCalls==0,"keyboard-stage reset ignored");
            if (resetAt==FIXTURE_STOP_TEXT) require(stages[3]==0,"SDL_Stop reentry ignored");
            require(quitEvents==0,"reentrant callback queued SDL_QUIT");
        } else if (mode=="concurrent-reset") {
            observer=holdingObserver; mkxp_requestTerminate(); require(queued==1,"not queued");
            Pending item=queue[0]; queued=0;
            std::thread callback([item]{item.callback(item.context);});
            { std::unique_lock<std::mutex> lock(rendezvous); cv.wait(lock,[]{return entered;}); }
            bool acquired=s_sessionCallbackMutex.try_lock();
            if (acquired) s_sessionCallbackMutex.unlock();
            require(!acquired,"callback does not hold session mutex across external observer");
            std::thread reset([]{
                { std::lock_guard<std::mutex> lock(rendezvous); resetAttempted=true; cv.notify_all(); }
                fixture_reset_termination_boundary();
            });
            { std::unique_lock<std::mutex> lock(rendezvous); cv.wait(lock,[]{return resetAttempted;});
              releaseCallback=true; cv.notify_all(); }
            callback.join(); reset.join();
            require(!mkxp_isTerminationReady() && !s_terminateRequested.load(),"reset did not serialize after callback");
            require(quitEvents==0,"concurrent callback left SDL_QUIT");
        } else if (mode=="epoch-exhaustion") {
            { std::lock_guard<std::recursive_mutex> lock(s_sessionCallbackMutex);
              s_sessionCallbackEpoch=std::numeric_limits<uintptr_t>::max(); }
            fixture_reset_termination_boundary();
            require(s_sessionCallbackEpoch==0,"epoch did not close at exhaustion");
            mkxp_requestTerminate(); fixture_reset_termination_boundary(); mkxp_requestTerminate();
            require(!queued && !mkxp_isTerminationReady() && !stages[1],"exhausted epoch reused");
        } else if (mode=="eventloop-ready" || mode=="eventloop-timeout") {
            if (mode=="eventloop-ready") { fixtureMain=true; mkxp_requestTerminate(); }
            fixture_eventloop_probe();
            require(mode=="eventloop-ready"?waits==0:waits==1 && lastTimeout==16,
                    "event loop did not check readiness before bounded wait");
        } else throw std::runtime_error("unknown case");
        std::printf("PASS %s\n",argv[1]); return 0;
    } catch (const std::exception &error) {
        std::fprintf(stderr,"FAIL %s\n",error.what()); return 1;
    }
}
