#ifndef RPGMR_PRESENTATION_STATE_LEDGER_H
#define RPGMR_PRESENTATION_STATE_LEDGER_H

#include <atomic>
#include <cstdint>
#include <limits>

namespace RPGMRPresentationState {

/*
 * One opaque value carries both the desired open/closed bit and a monotonic
 * generation. A worker must compare the complete token immediately before it
 * commits native presentation state; comparing only the boolean would permit
 * an ABA foreground/inactive/foreground cycle to revive an old transaction.
 */
class Ledger {
public:
    explicit Ledger(bool initiallyClosed)
        : desiredState_(encode(1, initiallyClosed)) {}

    uint64_t request(bool closed) {
        uint64_t observed =
            desiredState_.load(std::memory_order_acquire);
        for (;;) {
            const uint64_t generation = observed >> 1;
            const uint64_t nextGeneration =
                generation >= maxGeneration() ? 1 : generation + 1;
            const uint64_t desired = encode(nextGeneration, closed);
            if (desiredState_.compare_exchange_weak(
                    observed,
                    desired,
                    std::memory_order_acq_rel,
                    std::memory_order_acquire)) {
                return desired;
            }
        }
    }

    bool isCurrent(uint64_t token) const {
        return token != 0 &&
            desiredState_.load(std::memory_order_acquire) == token;
    }

    uint64_t current() const {
        return desiredState_.load(std::memory_order_acquire);
    }

    static bool isClosed(uint64_t token) {
        return (token & 1U) != 0;
    }

private:
    static constexpr uint64_t maxGeneration() {
        return std::numeric_limits<uint64_t>::max() >> 1;
    }

    static constexpr uint64_t encode(
        uint64_t generation,
        bool closed
    ) {
        return (generation << 1) | (closed ? 1U : 0U);
    }

    std::atomic<uint64_t> desiredState_;
};

} // namespace RPGMRPresentationState

#endif
