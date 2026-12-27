#ifndef EFFECT_DECODE_QUEUE_H
#define EFFECT_DECODE_QUEUE_H

#include <condition_variable>
#include <deque>
#include <functional>
#include <memory>
#include <string>
#include <thread>
#include <vector>

// Decodes long sound effects on their own thread, so that a jingle of half a
// minute does not stop the frame that plays it. It sounds as soon as it is
// decoded, exactly as when the game waited for it.
//
// Every method but the constructor and destructor is called with `mutex` held,
// and `finish` runs with it held too: an effect is always either queued here or
// already in its owner's cache, never in between.
template <class Mutex, class Source>
class EffectDecodeQueue
{
public:
	struct Play
	{
		int volume;
		int pitch;
	};
	using Decode = std::function<void(Source &)>;
	using Finish = std::function<void(const std::string &, Source &, const std::vector<Play> &)>;

	EffectDecodeQueue(Mutex &mutex, Decode decode, Finish finish)
	    : mutex(mutex), decode(std::move(decode)), finish(std::move(finish)), quitting(false)
	{}

	// Effects still waiting are dropped; the one being decoded is waited for.
	~EffectDecodeQueue()
	{
		mutex.lock();
		quitting = true;
		wake.notify_all();
		mutex.unlock();
		if (worker.joinable())
			worker.join();
	}

	// True when the effect is already on its way: it will sound once more.
	bool playIfQueued(const std::string &name, Play play)
	{
		for (auto &job : jobs)
			if (job->name == name)
			{
				job->plays.push_back(play);
				return true;
			}
		return false;
	}

	void push(const std::string &name, std::unique_ptr<Source> source, Play play)
	{
		jobs.emplace_back(new Job{name, std::move(source), {play}});
		if (!worker.joinable())
			worker = std::thread([this] { run(); });
		wake.notify_all();
	}

	// Effects on their way are kept for later but do not sound.
	void silence()
	{
		for (auto &job : jobs)
			job->plays.clear();
	}

	// Waits until everything requested so far is sounding.
	void drain()
	{
		idle.wait(mutex, [this] { return jobs.empty() || quitting; });
	}

private:
	struct Job
	{
		std::string name;
		std::unique_ptr<Source> source;
		std::vector<Play> plays;
	};

	void run()
	{
		mutex.lock();
		for (;;)
		{
			wake.wait(mutex, [this] { return quitting || !jobs.empty(); });
			if (quitting)
				break;
			// The job stays queued while it is decoded: it can still be
			// asked to play again, or to be silent.
			Job &job = *jobs.front();
			mutex.unlock();
			decode(*job.source);
			mutex.lock();
			if (quitting)
				break;
			finish(job.name, *job.source, job.plays);
			jobs.pop_front();
			if (jobs.empty())
				idle.notify_all();
		}
		mutex.unlock();
	}

	Mutex &mutex;
	const Decode decode;
	const Finish finish;
	std::deque<std::unique_ptr<Job>> jobs;
	std::condition_variable_any wake;
	std::condition_variable_any idle;
	std::thread worker;
	bool quitting;
};

#endif // EFFECT_DECODE_QUEUE_H
