#include "bridge_callback.h"
#include <atomic>
#include <condition_variable>
#include <cstdio>
#include <cstdlib>
#include <functional>
#include <string>
#include <thread>
#include <vector>

static void require(bool condition, const char *message) {
    if (!condition) { std::fprintf(stderr, "FAIL: %s\n", message); std::abort(); }
}
using Fn = void (*)(int, void *);
using Callback = BridgeCallback<Fn>;
struct Counts {
    std::atomic<int> releases{0}, calls{0};
};
struct Payload {
    Counts *counts;
    int role;
    unsigned magic = 0x51afe123;
    std::function<void()> onRelease;
    Payload(Counts &counts, int role) : counts(&counts), role(role) {}
};
static void release(void *pointer) {
    auto *p = static_cast<Payload *>(pointer);
    require(p->magic == 0x51afe123, "release live payload exactly once");
    auto action = std::move(p->onRelease);
    p->counts->releases.fetch_add(1);
    p->magic = 0;
    delete p;
    if (action) action();
}
static void invoke(int role, int value, void *pointer) {
    auto *p = static_cast<Payload *>(pointer);
    require(value == 77 && p && p->magic == 0x51afe123, "callback live userdata/argument");
    require(p->role == role, "function and userdata from the same registration");
    p->counts->calls.fetch_add(1);
}
static void callA(int value, void *p) { invoke(0, value, p); }
static void callB(int value, void *p) { invoke(1, value, p); }
static Fn fn(int role) { return role ? callB : callA; }

static void invalidAndDuplicate() {
    BridgeCallbackContexts contexts;
    Counts count;
    auto *p = new Payload(count, 0);
    require(!contexts.adopt(nullptr, release), "null userdata rejected");
    require(!contexts.adopt(p, nullptr), "null releaser rejected without transfer");
    contexts.retire(nullptr);
    contexts.retire(p);
    require(count.releases == 0, "invalid adopt/retire takes no ownership");
    require(contexts.adopt(p, release), "valid ownership accepted");
    require(!contexts.adopt(p, release), "duplicate ownership rejected");
    auto lease = contexts.find(p);
    contexts.retire(p);
    contexts.retire(p);
    require(!contexts.find(p) && count.releases == 0, "retirement removes lookup, keeps lease alive");
    lease.reset();
    require(count.releases == 1, "one owned reference released exactly once");
}

static void handoff() {
    BridgeCallbackContexts contexts;
    Callback cb(contexts);
    Counts a, b;
    auto *pa = new Payload(a, 0);
    auto *pb = new Payload(b, 1);
    require(contexts.adopt(pa, release), "adopt A"); cb.set(callA, pa);
    std::mutex mutex; std::condition_variable cv;
    bool captured = false, proceed = false;
    std::thread reader([&] {
        auto snapshot = cb.snapshot();
        { std::lock_guard<std::mutex> lock(mutex); captured = true; } cv.notify_one();
        { std::unique_lock<std::mutex> lock(mutex); cv.wait(lock, [&] { return proceed; }); }
        snapshot->fn(77, snapshot->userdata);
    });
    { std::unique_lock<std::mutex> lock(mutex); cv.wait(lock, [&] { return captured; }); }
    cb.clear(); contexts.retire(pa);
    require(a.releases == 0, "in-flight snapshot retains retired A");
    require(contexts.adopt(pb, release), "adopt B"); cb.set(callB, pb); cb.fire(77);
    { std::lock_guard<std::mutex> lock(mutex); proceed = true; } cv.notify_one(); reader.join();
    require(a.releases == 1 && a.calls == 1, "old snapshot invokes A and releases once");
    require(b.releases == 0 && b.calls == 1, "new registration invokes B independently");
    cb.clear(); contexts.retire(pb);
    require(b.releases == 1, "B released exactly once");
}

static Callback *selfCallback;
static BridgeCallbackContexts *selfContexts;
static void selfRetiring(int value, void *pointer) {
    selfCallback->clear(); selfContexts->retire(pointer);
    invoke(0, value, pointer); // fire's snapshot must still keep this alive
    require(static_cast<Payload *>(pointer)->counts->releases == 0, "self retirement defers release until return");
}
static void selfRetire() {
    Counts count; BridgeCallbackContexts contexts; Callback cb(contexts);
    selfCallback = &cb; selfContexts = &contexts;
    auto *p = new Payload(count, 0); require(contexts.adopt(p, release), "adopt self");
    cb.set(selfRetiring, p); cb.fire(77); cb.fire(77);
    require(!cb.isSet() && count.calls == 1 && count.releases == 1, "self retirement completes without deadlock");
}

static void reentrantRelease(bool releaseByClear) {
    Counts a, b; BridgeCallbackContexts contexts; Callback cb(contexts);
    auto *pa = new Payload(a, 0);
    pa->onRelease = [&] {
        auto *pb = new Payload(b, 1);
        require(contexts.adopt(pb, release), "reentrant adoption");
        cb.set(callB, pb); cb.fire(77); cb.clear(); contexts.retire(pb);
    };
    require(contexts.adopt(pa, release), "adopt reentrant A"); cb.set(callA, pa);
    if (releaseByClear) { contexts.retire(pa); cb.clear(); }
    else { cb.clear(); contexts.retire(pa); }
    require(a.releases == 1 && b.releases == 1 && b.calls == 1, "release reenters registry/slot outside locks");
}

static void thirteenSlots() {
    Counts count; BridgeCallbackContexts contexts;
    std::vector<std::unique_ptr<Callback>> slots;
    auto *p = new Payload(count, 0); require(contexts.adopt(p, release), "adopt shared owner");
    for (int i = 0; i != 13; ++i) { slots.emplace_back(new Callback(contexts)); slots.back()->set(callA, p); }
    auto retained = slots.back()->snapshot();
    for (auto &slot : slots) slot->fire(77);
    for (auto &slot : slots) slot->clear(); contexts.retire(p);
    require(count.calls == 13 && count.releases == 0, "thirteen cleared slots retain pending snapshot");
    retained->fn(77, retained->userdata); retained.reset();
    require(count.calls == 14 && count.releases == 1, "shared owner released once after all thirteen slots");
}

static void legacyUnowned() {
    Counts count; Payload stack(count, 0); BridgeCallbackContexts contexts; Callback cb(contexts);
    cb.set(callA, &stack); auto snapshot = cb.snapshot();
    require(!snapshot->owner, "legacy pointer remains unowned");
    cb.clear(); contexts.retire(&stack); snapshot->fn(77, snapshot->userdata); snapshot.reset();
    require(count.calls == 1 && count.releases == 0, "legacy owner lifetime stays caller responsibility");
}

static void stress() {
    Counts count; BridgeCallbackContexts contexts; Callback cb(contexts);
    std::atomic<bool> stop{false}; std::atomic<int> snapshots{0};
    auto *current = new Payload(count, 0); require(contexts.adopt(current, release), "initial stress adopt");
    cb.set(callA, current);
    std::thread reader([&] {
        while (!stop.load()) {
            auto snapshot = cb.snapshot();
            if (snapshot) { snapshot->fn(77, snapshot->userdata); snapshots.fetch_add(1); }
        }
    });
    while (!snapshots.load()) std::this_thread::yield();
    for (int i = 1; i != 1000; ++i) {
        cb.clear(); contexts.retire(current);
        current = new Payload(count, i % 2);
        require(contexts.adopt(current, release), "stress new adoption"); cb.set(fn(i % 2), current);
        std::this_thread::yield();
    }
    cb.clear(); contexts.retire(current); stop.store(true); reader.join();
    require(count.releases == 1000 && count.calls > 0, "1000 owners exactly released under concurrent snapshots");
}

int main(int argc, char **argv) {
    require(argc == 2, "one case argument"); std::string name(argv[1]);
    if (name == "invalid-duplicate") invalidAndDuplicate();
    else if (name == "concurrent-handoff") handoff();
    else if (name == "self-retire") selfRetire();
    else if (name == "registry-release-reentry") reentrantRelease(false);
    else if (name == "slot-release-reentry") reentrantRelease(true);
    else if (name == "thirteen-slots") thirteenSlots();
    else if (name == "legacy-unowned") legacyUnowned();
    else if (name == "stress-1000") stress();
    else require(false, "unknown case");
    std::printf("PASS %s\n", argv[1]);
}
