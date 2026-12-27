#include "presentation_state_ledger.h"

#include <atomic>
#include <cassert>
#include <thread>

int main() {
    using RPGMRPresentationState::Ledger;

    Ledger ledger(true);
    const uint64_t initial = ledger.current();
    assert(Ledger::isClosed(initial));

    const uint64_t open1 = ledger.request(false);
    const uint64_t close1 = ledger.request(true);
    const uint64_t open2 = ledger.request(false);
    assert(!ledger.isCurrent(open1));
    assert(!ledger.isCurrent(close1));
    assert(ledger.isCurrent(open2));
    assert(!Ledger::isClosed(open2));

    std::atomic<bool> oldWorkerChecked{false};
    std::atomic<bool> releaseOldWorker{false};
    std::atomic<bool> oldWorkerCommitted{false};
    const uint64_t inFlightOpen = ledger.request(false);
    std::thread oldWorker([&] {
        assert(ledger.isCurrent(inFlightOpen));
        oldWorkerChecked.store(true, std::memory_order_release);
        while (!releaseOldWorker.load(std::memory_order_acquire))
            std::this_thread::yield();
        oldWorkerCommitted.store(
            ledger.isCurrent(inFlightOpen),
            std::memory_order_release);
    });
    while (!oldWorkerChecked.load(std::memory_order_acquire))
        std::this_thread::yield();
    const uint64_t immediateClose = ledger.request(true);
    releaseOldWorker.store(true, std::memory_order_release);
    oldWorker.join();

    assert(!oldWorkerCommitted.load(std::memory_order_acquire));
    assert(ledger.isCurrent(immediateClose));
    assert(Ledger::isClosed(immediateClose));
    return 0;
}
