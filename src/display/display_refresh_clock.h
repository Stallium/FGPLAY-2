#ifndef DISPLAY_REFRESH_CLOCK_H
#define DISPLAY_REFRESH_CLOCK_H

#include <atomic>
#include <cstdint>

/* When the display showing the game refreshes, in SDL performance counter
 * ticks (mach time on macOS). Frame pacing uses it to hand each picture over
 * at the same point of a refresh. Off until follow() is called; elsewhere than
 * macOS the refresh stays unknown. */
class DisplayRefreshClock
{
public:
	DisplayRefreshClock() : link(0), display(0), pointX(0), pointY(0), anchor(0), period(0) {}
	~DisplayRefreshClock() { stop(); }

	/* Follows the display that contains this point of the desktop. */
	void follow(int x, int y);
	void stop();

	/* False while unknown: not following, or the display is asleep. */
	bool read(uint64_t *anchor, uint64_t *period) const;

	/* From the display's own thread. */
	void refreshed(uint64_t time, uint64_t length);

private:
	void *link;
	uint32_t display;
	int pointX, pointY;
	std::atomic<uint64_t> anchor;
	std::atomic<uint64_t> period;

	DisplayRefreshClock(const DisplayRefreshClock &);
	DisplayRefreshClock &operator=(const DisplayRefreshClock &);
};

#endif
