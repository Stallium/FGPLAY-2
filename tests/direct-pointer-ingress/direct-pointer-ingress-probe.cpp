#include "direct_pointer_ingress.h"

#include <atomic>
#include <chrono>
#include <cstdlib>
#include <future>
#include <iostream>

namespace
{
void require(bool condition, const char *message)
{
    if (condition)
        return;
    std::cerr << "FAIL: " << message << std::endl;
    std::exit(1);
}
}

int main()
{
    using namespace std::chrono_literals;

    DirectPointerIngressGate gate;
    gate.open();

    std::promise<void> publisherEnteredPromise;
    std::future<void> publisherEntered =
        publisherEnteredPromise.get_future();
    std::promise<void> releasePublisherPromise;
    std::shared_future<void> releasePublisher =
        releasePublisherPromise.get_future().share();
    std::atomic<uint64_t> publishedGeneration{0};

    std::future<bool> publisher = std::async(
        std::launch::async,
        [&] {
            return gate.publish([&](uint64_t generation) {
                publishedGeneration.store(
                    generation, std::memory_order_release);
                publisherEnteredPromise.set_value();
                releasePublisher.wait();
                return true;
            });
        });
    publisherEntered.wait();

    std::future<void> closer = std::async(
        std::launch::async,
        [&] {
            gate.close([] {});
        });
    require(
        closer.wait_for(50ms) == std::future_status::timeout,
        "close returned while a publisher callback was still in flight");

    releasePublisherPromise.set_value();
    require(publisher.get(), "the admitted publisher did not complete");
    closer.get();
    require(!gate.ready(), "close did not leave admission closed");
    require(
        publishedGeneration.load(std::memory_order_acquire) !=
            gate.generation(),
        "close did not invalidate the generation of an in-flight payload");
    require(
        !gate.publish([](uint64_t) { return true; }),
        "a payload was admitted after close returned");

    gate.open();
    const uint64_t beforeInvalidation = gate.generation();
    std::atomic<bool> mutationRan{false};
    gate.invalidate([&] {
        mutationRan.store(true, std::memory_order_release);
    });
    require(mutationRan.load(std::memory_order_acquire),
            "invalidation mutation did not run under the gate");
    require(gate.generation() > beforeInvalidation,
            "invalidation did not advance the payload generation");
    require(gate.ready(),
            "non-terminal invalidation unexpectedly closed future input");

    const uint64_t restorableBoundary = gate.invalidate([] {});
    std::atomic<bool> restoreRan{false};
    require(
        gate.invalidateIfGeneration(restorableBoundary, [&] {
            restoreRan.store(true, std::memory_order_release);
        }),
        "an uncontested failed-mutation restore was rejected");
    require(
        restoreRan.load(std::memory_order_acquire),
        "the accepted restore mutation did not run");

    const uint64_t staleBoundary = gate.invalidate([] {});
    gate.invalidate([] {
        /* Models either a lifecycle close or a newer Graphics surface ACK. */
    });
    std::atomic<bool> staleRestoreRan{false};
    require(
        !gate.invalidateIfGeneration(staleBoundary, [&] {
            staleRestoreRan.store(true, std::memory_order_release);
        }),
        "an old failed-mutation restore crossed a newer ingress boundary");
    require(
        !staleRestoreRan.load(std::memory_order_acquire),
        "a rejected stale restore still mutated ingress state");

    std::atomic<bool> surfaceAdmissionOpen{false};
    gate.invalidate([] {
        /* Models the synchronous geometry/lifecycle close. */
    });
    require(
        !gate.publish([&](uint64_t) {
            return surfaceAdmissionOpen.load(std::memory_order_acquire);
        }),
        "ready=true admitted a direct payload while its surface was closed");
    surfaceAdmissionOpen.store(true, std::memory_order_release);
    gate.invalidate([] {
        /* Models the exact Graphics ACK/open generation. */
    });
    require(
        gate.publish([&](uint64_t) {
            return surfaceAdmissionOpen.load(std::memory_order_acquire);
        }),
        "the exact surface reopen did not restore direct publication");

    std::cout
        << "OK: direct pointer ingress serializes publish, close and "
           "generation-bound restore with effective surface admission"
        << std::endl;
    return 0;
}
