#include "display_refresh_clock.h"

#if defined(__APPLE__)

#include <CoreGraphics/CoreGraphics.h>
#include <CoreVideo/CoreVideo.h>
#include <mach/mach_time.h>

/* CVDisplayLink still is the only refresh clock for a window owned by SDL:
 * its replacements need a view or a screen object on the main thread. */
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

static CVReturn displayRefreshed(CVDisplayLinkRef, const CVTimeStamp *,
                                 const CVTimeStamp *output, CVOptionFlags,
                                 CVOptionFlags *, void *context)
{
	if (output->videoTimeScale <= 0 || output->videoRefreshPeriod <= 0)
		return kCVReturnSuccess;

	mach_timebase_info_data_t base;
	mach_timebase_info(&base);
	const double seconds = static_cast<double>(output->videoRefreshPeriod) /
	                       output->videoTimeScale;
	static_cast<DisplayRefreshClock *>(context)->refreshed(
	    output->hostTime,
	    static_cast<uint64_t>(seconds * 1e9 * base.denom / base.numer));
	return kCVReturnSuccess;
}

void DisplayRefreshClock::follow(int x, int y)
{
	if (link && x == pointX && y == pointY)
		return;
	pointX = x;
	pointY = y;

	CGDirectDisplayID current = kCGNullDirectDisplay;
	uint32_t found = 0;
	if (CGGetDisplaysWithPoint(CGPointMake(x, y), 1, &current, &found) != kCGErrorSuccess || !found)
		current = CGMainDisplayID();
	if (link && display == current)
		return;

	stop();
	CVDisplayLinkRef created = NULL;
	if (CVDisplayLinkCreateWithCGDisplay(current, &created) != kCVReturnSuccess)
		return;
	CVDisplayLinkSetOutputCallback(created, &displayRefreshed, this);
	CVDisplayLinkStart(created);
	link = created;
	display = current;
}

void DisplayRefreshClock::stop()
{
	if (!link)
		return;
	CVDisplayLinkRef running = static_cast<CVDisplayLinkRef>(link);
	/* Returns once the callback can no longer run. */
	CVDisplayLinkStop(running);
	CVDisplayLinkRelease(running);
	link = 0;
	period.store(0, std::memory_order_release);
}

bool DisplayRefreshClock::read(uint64_t *lastRefresh, uint64_t *length) const
{
	const uint64_t known = period.load(std::memory_order_acquire);
	const uint64_t last = anchor.load(std::memory_order_acquire);
	const uint64_t now = mach_absolute_time();
	if (known == 0 || (now > last && now - last > known * 30))
		return false;
	*lastRefresh = last;
	*length = known;
	return true;
}

#else

void DisplayRefreshClock::follow(int, int) {}
void DisplayRefreshClock::stop() {}
bool DisplayRefreshClock::read(uint64_t *, uint64_t *) const { return false; }

#endif

void DisplayRefreshClock::refreshed(uint64_t time, uint64_t length)
{
	anchor.store(time, std::memory_order_release);
	period.store(length, std::memory_order_release);
}
