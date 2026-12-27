#ifndef FAST_FORWARD_CADENCE_H
#define FAST_FORWARD_CADENCE_H

#include <algorithm>
#include <cmath>
#include <cstdint>

// Decides which simulation ticks reach the screen during fast-forward, and
// when each tick ends. Dependency-free: tests drive it with invented clocks.
//
// The picture follows the screen and the ticks are spread between two
// pictures, instead of showing one tick in N at whatever moment it ends:
//  - a game whose frame rate divides the refresh rate keeps one picture per
//    nominal frame, always the same number of refreshes apart;
//  - a game that does not (40 FPS on 60 Hz) gets one picture per refresh, with
//    the ticks shared out as evenly as whole ticks allow (3, 3, 2 at x4). At
//    its nominal rate the same motion would arrive as 4, 4, 0.
// Ticks that will not be shown are known before drawing, so they cost no
// compositing. A device that cannot run them all in time still gets its
// picture on the refresh, and up to one picture's worth of ticks is owed.
class FastForwardCadence
{
public:
    // The display's refresh times, in the same unit as every other time here.
    // A zero period means that they are unknown.
    struct Grid
    {
        std::uint64_t anchor;
        std::uint64_t period;
    };

    FastForwardCadence()
        : nominal_(1), scale_(1), started_(false), picture_(0), next_(0),
          deadline_(0), resumed_(0), planned_(1), done_(0), balance_(0)
    {}

    void configure(std::uint64_t frequency, std::uint32_t framesPerSecond,
                   int milliscale)
    {
        nominal_ = static_cast<double>(std::max<std::uint64_t>(frequency, 1)) /
                   std::max<std::uint32_t>(framesPerSecond, 1);
        scale_ = std::max(milliscale, 1000) / 1000.0;
        restart();
    }

    // The next tick is shown at once and the plan starts from it.
    void restart()
    {
        started_ = false;
        deadline_ = 0;
        balance_ = 0;
    }

    // The game finished one tick at `now`. Returns whether it is shown;
    // deadline() is then the moment its time is over.
    bool finishTick(std::uint64_t now, Grid grid)
    {
        const std::uint64_t work =
            resumed_ != 0 && now > resumed_ ? now - resumed_ : 0;
        if (!started_)
        {
            started_ = true;
            picture_ = refreshBefore(now, grid);
            deadline_ = resumed_ = now;
            plan(grid);
            return true;
        }

        ++done_;
        const double refresh =
            grid.period > 0 ? static_cast<double>(grid.period) : nominal_;
        // A late tick may still end shortly after the refresh it aims at and
        // be displayed by the following one like any other.
        const double limit = static_cast<double>(next_) + refresh / 4;
        const bool noTimeForAnother =
            static_cast<double>(now) + static_cast<double>(work) > limit;
        if (done_ < planned_ && !noTimeForAnother)
        {
            const double span = static_cast<double>(next_ - picture_);
            deadline_ = picture_ +
                static_cast<std::uint64_t>(span * done_ / planned_);
            resumed_ = std::max(now, deadline_);
            return false;
        }

        deadline_ = next_;
        balance_ -= done_;
        if (static_cast<double>(now) <= limit)
        {
            picture_ = next_;
        }
        else
        {
            // Missed the refresh: continue from the current one. A stall
            // (loading, a pause) is forgiven; anything shorter is owed.
            const std::uint64_t current = std::max(refreshBefore(now, grid), next_);
            const double late = static_cast<double>(current - next_);
            balance_ = late > 2 * nominal_
                ? 0
                : balance_ + late / (nominal_ / scale_);
            picture_ = current;
        }
        resumed_ = std::max(now, deadline_);
        plan(grid);
        return true;
    }

    std::uint64_t deadline() const { return deadline_; }

private:
    // Last refresh at or before `time`, plus the guard that keeps a picture
    // clear of the refresh itself.
    std::uint64_t refreshBefore(std::uint64_t time, Grid grid) const
    {
        if (grid.period == 0)
            return time;
        const double period = static_cast<double>(grid.period);
        const double steps = std::floor(
            (static_cast<double>(time) - static_cast<double>(grid.anchor)) / period);
        return onGrid(steps, grid);
    }

    std::uint64_t onGrid(double steps, Grid grid) const
    {
        const std::int64_t time =
            static_cast<std::int64_t>(grid.anchor) +
            static_cast<std::int64_t>(steps) *
                static_cast<std::int64_t>(grid.period) +
            static_cast<std::int64_t>(guard(grid));
        return time > 0 ? static_cast<std::uint64_t>(time) : 0;
    }

    std::uint64_t guard(Grid grid) const
    {
        // Two milliseconds at most, a sixth of a refresh on fast displays.
        const std::uint64_t cap = static_cast<std::uint64_t>(nominal_ / 12);
        return std::min(grid.period / 6, cap);
    }

    // Chooses the next picture and how many ticks lead to it.
    void plan(Grid grid)
    {
        const double tick = nominal_ / scale_;
        double spacing = nominal_;
        double exact = scale_;
        if (grid.period > 0)
        {
            const double period = static_cast<double>(grid.period);
            const double refreshes = nominal_ / period;
            const double whole = std::floor(refreshes + 0.5);
            const bool divides =
                whole >= 1 && std::fabs(refreshes - whole) < 0.02 * whole;
            spacing = divides ? whole * period : period;
            // A game whose rate divides the refresh rate gets exactly N ticks
            // per picture; a 59.94 Hz panel must not add or drop one.
            exact = divides ? scale_ : period / tick;
        }

        balance_ = std::min(balance_, exact);
        double target = static_cast<double>(picture_);
        do
        {
            target += spacing;
            balance_ += exact;
        } while (balance_ + 0.001 < 1);

        next_ = static_cast<std::uint64_t>(target);
        if (grid.period > 0)
        {
            const double period = static_cast<double>(grid.period);
            next_ = onGrid(std::floor((target - guard(grid) -
                                       static_cast<double>(grid.anchor)) /
                                          period + 0.5),
                           grid);
            if (next_ <= picture_)
                next_ = picture_ + grid.period;
        }
        planned_ = static_cast<int>(std::floor(balance_ + 0.001));
        done_ = 0;
    }

    double nominal_;
    double scale_;
    bool started_;
    std::uint64_t picture_;
    std::uint64_t next_;
    std::uint64_t deadline_;
    std::uint64_t resumed_;
    int planned_;
    int done_;
    double balance_;
};

#endif
