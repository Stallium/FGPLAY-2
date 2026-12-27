#include <atomic>
#include <condition_variable>
#include <mutex>
#include <string>
#include <thread>
#include <vector>
#include <cstdio>
#include <chrono>
#include <pthread.h>
#include <CoreFoundation/CoreFoundation.h>
#include <dispatch/dispatch.h>
using mkxp_ErrorMessageCallback = void (*)(const char *, void *);
struct CallbackStub {
    std::mutex mutex;
    mkxp_ErrorMessageCallback callback=nullptr;
    void *context=nullptr;
    void set(mkxp_ErrorMessageCallback cb,void *p) { std::lock_guard<std::mutex> lock(mutex);callback=cb;context=p; }
    void fire(const char *s) { mkxp_ErrorMessageCallback cb;void *p;{std::lock_guard<std::mutex> lock(mutex);cb=callback;p=context;}if(cb)cb(s,p); }
};
static CallbackStub s_errorMsgCb;
static std::mutex s_errorMsgMutex;
static std::string s_errorMessage;
static std::mutex s_errorDismissMutex;
static std::condition_variable s_errorDismissCV;
static std::atomic<bool> s_errorDismissed{false};
static std::atomic<bool> s_errorAwaitingDismiss{false};
void mkxp_signalErrorDismissed(void);
// The pause answered from inside a notice: test-game-interruptions.py.
static void mkxp_servicePresentationDrain() {}
static void mkxp_checkPause() {}
#include "extracted.h"
struct Capture {
    std::mutex mutex;
    std::condition_variable condition;
    std::vector<std::string> messages;
    bool immediate;
    explicit Capture(bool value):immediate(value){}
    static void callback(const char *message,void *context) {
        auto &c=*static_cast<Capture *>(context);
        {std::lock_guard<std::mutex> lock(c.mutex);c.messages.emplace_back(message);}
        c.condition.notify_all();
        if(c.immediate)mkxp_signalErrorDismissed();
    }
    bool seen(std::size_t n) {std::unique_lock<std::mutex> lock(mutex);return condition.wait_for(lock,std::chrono::seconds(2),[&]{return messages.size()>=n;});}
};
static int replay() {
    Capture a(true),b(true);
    mkxp_setErrorMessageCallback(Capture::callback,&a);
    mkxp_presentErrorAndWait("A");
    mkxp_setErrorMessageCallback(nullptr,nullptr);
    mkxp_setErrorMessageCallback(Capture::callback,&b);
    const std::size_t replayCount=b.messages.size();
    mkxp_presentErrorAndWait("B");
    bool okay=a.messages==std::vector<std::string>{"A"} && b.messages==std::vector<std::string>{"B"};
    std::printf("case=replay replayCount=%zu aCount=%zu bCount=%zu last=%s pass=%d\n",replayCount,a.messages.size(),b.messages.size(),b.messages.back().c_str(),okay);
    mkxp_setErrorMessageCallback(nullptr,nullptr);return okay?0:1;
}
static int early() {
    Capture c(true);mkxp_setErrorMessageCallback(Capture::callback,&c);
    for(int i=0;i<20;++i)mkxp_presentErrorAndWait("early");
    bool okay=c.messages.size()==20 && !s_errorAwaitingDismiss.load();
    mkxp_signalErrorDismissed();
    std::printf("case=early count=%zu pass=%d\n",c.messages.size(),okay);return okay?0:1;
}
static int worker() {
    Capture c(false);mkxp_setErrorMessageCallback(Capture::callback,&c);
    for(int i=0;i<2;++i) {
        const char *message=i==0?"A":"B";
        std::thread waiter([&]{mkxp_presentErrorAndWait(message);});
        if(!c.seen(static_cast<std::size_t>(i+1)))std::abort();
        // Synchronize with the actual wait mutex, without a sleep. The signal
        // can legitimately arrive before or during wait; both must complete.
        {std::lock_guard<std::mutex> lock(s_errorDismissMutex);}
        std::thread signaler([]{mkxp_signalErrorDismissed();});
        signaler.join();waiter.join();
    }
    bool okay=c.messages==std::vector<std::string>{"A","B"} && !s_errorAwaitingDismiss.load();
    std::printf("case=worker count=%zu pass=%d\n",c.messages.size(),okay);return okay?0:1;
}
// The notice is drawn by the main thread itself: an error raised there must
// keep its run loop alive, or nobody could ever dismiss it.
static int mainThread() {
    Capture c(false);mkxp_setErrorMessageCallback(Capture::callback,&c);
    dispatch_async_f(dispatch_get_main_queue(),nullptr,[](void *){mkxp_signalErrorDismissed();});
    mkxp_presentErrorAndWait("main");
    bool okay=c.messages==std::vector<std::string>{"main"} && !s_errorAwaitingDismiss.load();
    std::printf("case=main count=%zu pass=%d\n",c.messages.size(),okay);return okay?0:1;
}
int main(int argc,char **argv) {
    if(argc!=2)return 2;
    std::string test=argv[1];
    if(test=="replay")return replay();if(test=="early")return early();if(test=="worker")return worker();if(test=="main")return mainThread();return 2;
}
