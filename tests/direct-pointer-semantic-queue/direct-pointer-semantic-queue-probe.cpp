#include "direct_pointer_semantic_queue.h"

#include <cstdlib>
#include <iostream>

namespace
{
typedef DirectPointerSemanticQueue<64> SemanticQueue;

void require(bool condition, const char *message)
{
    if (condition)
        return;
    std::cerr << "FAIL: " << message << std::endl;
    std::exit(1);
}

DirectPointerSemanticEvent event(
    int phase,
    uint64_t sequence,
    float x = 10.0f,
    float y = 20.0f,
    bool dragged = false)
{
    const DirectPointerSemanticEvent value = {
        phase,
        x,
        y,
        10.0f,
        20.0f,
        sequence,
        dragged
    };
    return value;
}
}

int main()
{
    SemanticQueue queue;

    for (uint64_t sequence = 1; sequence <= 31; ++sequence)
    {
        require(
            queue.append(event(MKXP_POINTER_PHASE_BEGAN, sequence)),
            "one of the first 31 BEGIN rows was rejected");
        require(
            queue.append(event(MKXP_POINTER_PHASE_ENDED, sequence)),
            "one of the first 31 END rows was rejected");
    }
    require(queue.count() == 62, "31 fast taps did not retain 62 rows");

    require(
        queue.append(event(MKXP_POINTER_PHASE_BEGAN, 32)),
        "the 32nd BEGIN did not consume row 63");
    require(queue.count() == 63, "the 32nd BEGIN did not leave 63 rows");
    require(
        queue.append(event(MKXP_POINTER_PHASE_ENDED, 32)),
        "the reserved 32nd END was rejected");
    require(queue.count() == 64, "the 32nd END did not fill row 64");
    require(
        !queue.append(event(MKXP_POINTER_PHASE_BEGAN, 33)),
        "a new BEGIN crossed the full semantic ring");
    require(queue.count() == 64, "rejected BEGIN mutated the full ring");

    for (uint64_t sequence = 1; sequence <= 32; ++sequence)
    {
        DirectPointerSemanticEvent row;
        require(queue.pop(&row), "missing BEGIN while draining saturated ring");
        require(
            row.phase == MKXP_POINTER_PHASE_BEGAN &&
                row.sequence == sequence,
            "saturated ring changed BEGIN ordering");
        require(queue.pop(&row), "missing END while draining saturated ring");
        require(
            row.phase == MKXP_POINTER_PHASE_ENDED &&
                row.sequence == sequence,
            "saturated ring changed END ordering");
    }
    require(queue.empty(), "saturated ring did not drain to empty");

    require(
        queue.append(event(MKXP_POINTER_PHASE_BEGAN, 70)),
        "drag BEGIN was rejected");
    require(
        queue.append(event(MKXP_POINTER_PHASE_MOVED, 70, 15.0f, 25.0f)),
        "first drag MOVE was rejected");
    for (int step = 0; step < 200; ++step)
    {
        require(
            queue.append(
                event(
                    MKXP_POINTER_PHASE_MOVED,
                    70,
                    16.0f + static_cast<float>(step),
                    26.0f + static_cast<float>(step),
                    true)),
            "coalesced drag MOVE was rejected");
    }
    require(queue.count() == 2, "drag MOVE burst did not coalesce");
    require(
        queue.append(
            event(MKXP_POINTER_PHASE_ENDED, 70, 215.0f, 225.0f, true)),
        "terminal row was lost after coalesced drag burst");
    require(queue.count() == 3, "coalesced drag has unexpected row count");

    const DirectPointerSemanticEvent cancellation =
        event(MKXP_POINTER_PHASE_CANCELLED, 70, 215.0f, 225.0f, true);
    require(
        queue.resetWithTerminal(&cancellation),
        "active reset could not publish cancellation");
    require(
        queue.count() == 1,
        "active reset retained old rows or published multiple cancellations");
    DirectPointerSemanticEvent remaining;
    require(queue.pop(&remaining), "active reset lost its cancellation");
    require(
        remaining.phase == MKXP_POINTER_PHASE_CANCELLED &&
            remaining.sequence == 70,
        "active reset published a row other than its cancellation");
    require(queue.empty(), "cancellation did not drain cleanly");

    require(
        queue.append(event(MKXP_POINTER_PHASE_BEGAN, 80)),
        "inactive-reset fixture could not enqueue an old row");
    require(
        queue.resetWithTerminal(nullptr),
        "inactive reset failed");
    require(
        queue.empty(),
        "inactive reset retained pre-boundary semantic rows");

    std::cout
        << "OK: semantic ring preserves 64 rows, reserves terminals, "
           "coalesces moves and resets to only the active cancellation"
        << std::endl;
    return 0;
}
