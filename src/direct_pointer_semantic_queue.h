#ifndef RPGMR_DIRECT_POINTER_SEMANTIC_QUEUE_H
#define RPGMR_DIRECT_POINTER_SEMANTIC_QUEUE_H

#include "app_bridge.h"

#include <cstddef>
#include <cstdint>

/*
 * The bounded semantic queue is header-only so EventThread and the executable
 * saturation probe exercise the same implementation. One slot is reserved
 * while accepting BEGAN/MOVED records; ENDED/CANCELLED may consume that final
 * slot. MOVED records for the same sequence coalesce at the tail.
 */
struct DirectPointerSemanticEvent
{
    int phase;
    float x;
    float y;
    float startX;
    float startY;
    uint64_t sequence;
    bool dragged;
};

template <std::size_t Capacity>
class DirectPointerSemanticQueue
{
public:
    static_assert(
        Capacity >= 2,
        "a direct-pointer queue needs progress and terminal capacity");

    DirectPointerSemanticQueue()
        : head_(0),
          count_(0)
    {
    }

    std::size_t count() const
    {
        return count_;
    }

    bool empty() const
    {
        return count_ == 0;
    }

    bool canAcceptBegin() const
    {
        return count_ < Capacity - 1;
    }

    bool append(const DirectPointerSemanticEvent &event)
    {
        if (event.phase < MKXP_POINTER_PHASE_BEGAN ||
            event.phase > MKXP_POINTER_PHASE_CANCELLED)
        {
            return false;
        }

        if (event.phase == MKXP_POINTER_PHASE_MOVED && count_ > 0)
        {
            const std::size_t tail =
                (head_ + count_ - 1) % Capacity;
            DirectPointerSemanticEvent &last = events_[tail];
            if (last.phase == MKXP_POINTER_PHASE_MOVED &&
                last.sequence == event.sequence)
            {
                last.x = event.x;
                last.y = event.y;
                last.dragged = event.dragged;
                return true;
            }
        }

        if ((event.phase == MKXP_POINTER_PHASE_BEGAN ||
             event.phase == MKXP_POINTER_PHASE_MOVED) &&
            !canAcceptBegin())
        {
            return false;
        }
        if (count_ >= Capacity)
            return false;

        const std::size_t tail = (head_ + count_) % Capacity;
        events_[tail] = event;
        ++count_;
        return true;
    }

    /*
     * Lifecycle/surface invalidation must erase every pre-boundary row. If a
     * sequence is active, its caller supplies exactly one cancellation record;
     * otherwise reset leaves the queue empty.
     */
    bool resetWithTerminal(
        const DirectPointerSemanticEvent *terminal)
    {
        clear();
        if (!terminal)
            return true;
        if (terminal->phase != MKXP_POINTER_PHASE_ENDED &&
            terminal->phase != MKXP_POINTER_PHASE_CANCELLED)
        {
            return false;
        }
        return append(*terminal);
    }

    bool pop(DirectPointerSemanticEvent *destination)
    {
        if (!destination || count_ == 0)
            return false;

        *destination = events_[head_];
        head_ = (head_ + 1) % Capacity;
        --count_;
        if (count_ == 0)
            head_ = 0;
        return true;
    }

    void clear()
    {
        head_ = 0;
        count_ = 0;
    }

private:
    DirectPointerSemanticEvent events_[Capacity];
    std::size_t head_;
    std::size_t count_;
};

#endif // RPGMR_DIRECT_POINTER_SEMANTIC_QUEUE_H
