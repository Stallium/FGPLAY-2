#!/usr/bin/env python3
"""Long sound effects are decoded on their own thread: none is lost, late or
heard after the game silenced it, and memory limits follow the device."""
import pathlib
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
ENGINE = ROOT / "ThirdParty/mkxp-z-apple-mobile"

PROBE = r"""
#include "effect_decode_queue.h"
#include "memory_budget.h"
#include <atomic>
#include <cassert>
#include <chrono>
#include <cstdio>
#include <mutex>

struct Effect { std::atomic<bool> *gate; bool decoded; };
using Queue = EffectDecodeQueue<std::mutex, Effect>;
struct Heard { std::string name; int volume; int pitch; };

static void waitFor(std::atomic<bool> &flag) {
    while (!flag) std::this_thread::sleep_for(std::chrono::milliseconds(1));
}

int main() {
    std::mutex mutex;
    std::vector<Heard> heard;
    std::vector<std::string> cached;
    std::atomic<bool> gate{false}, open{true};
    auto decode = [](Effect &effect) { waitFor(*effect.gate); effect.decoded = true; };
    auto finish = [&](const std::string &name, Effect &effect, const std::vector<Queue::Play> &plays) {
        assert(effect.decoded);
        assert(!mutex.try_lock());                       // the caller's lock is held
        cached.push_back(name);
        for (auto play : plays) heard.push_back({name, play.volume, play.pitch});
    };
    auto effect = [](std::atomic<bool> &g) { return std::unique_ptr<Effect>(new Effect{&g, false}); };

    {
        Queue queue(mutex, decode, finish);
        // The game goes on while the effect is decoded, and asking twice plays it twice.
        mutex.lock();
        queue.push("jingle", effect(gate), {80, 100});
        assert(heard.empty());
        assert(queue.playIfQueued("jingle", {60, 120}));
        assert(!queue.playIfQueued("other", {60, 120}));
        gate = true;
        queue.drain();
        assert(heard.size() == 2 && heard[0].volume == 80 && heard[1].pitch == 120);
        assert(!queue.playIfQueued("jingle", {60, 120})); // now it is in the cache

        // Order is kept, and draining waits for all of them.
        queue.push("a", effect(open), {1, 100});
        queue.push("b", effect(open), {2, 100});
        queue.drain();
        assert(heard.size() == 4 && heard[2].name == "a" && heard[3].name == "b");

        // A silenced effect is cached but not heard; asked for again, it is.
        std::atomic<bool> later{false};
        queue.push("stopped", effect(later), {3, 100});
        queue.push("again", effect(later), {4, 100});
        queue.silence();
        assert(queue.playIfQueued("again", {5, 100}));
        later = true;
        queue.drain();
        assert(cached.back() == "again" && heard.size() == 5 && heard[4].volume == 5);
        mutex.unlock();
    }
    {
        // Closing the game waits for the decoder and plays nothing more.
        std::atomic<bool> slow{false};
        std::thread release([&] { std::this_thread::sleep_for(std::chrono::milliseconds(30)); slow = true; });
        const size_t before = heard.size();
        {
            Queue queue(mutex, decode, finish);
            mutex.lock();
            queue.push("x", effect(slow), {1, 100});
            queue.push("y", effect(slow), {1, 100});
            mutex.unlock();
        }
        assert(heard.size() == before);
        release.join();
        Queue unused(mutex, decode, finish);              // never started a thread
    }

    const uint64_t mb = 1024 * 1024;
    const auto small = memoryBudgetFor(2000 * mb), medium = memoryBudgetFor(2900 * mb);
    const auto large = memoryBudgetFor(5600 * mb), unknown = memoryBudgetFor(0);
    assert(small.soundEffectBytes < medium.soundEffectBytes && medium.soundEffectBytes < large.soundEffectBytes);
    assert(small.releasedTextureBytes < medium.releasedTextureBytes);
    assert(small.frugalRuby && medium.frugalRuby && !large.frugalRuby);
    assert(memoryBudgetFor(3700 * mb).soundEffectBytes == large.soundEffectBytes);   // 4 GB devices
    assert(unknown.soundEffectBytes == large.soundEffectBytes);
    std::puts("effect decode queue and memory budget: PASS");
}
"""

with tempfile.TemporaryDirectory() as folder:
    source = pathlib.Path(folder) / "probe.cpp"
    source.write_text(PROBE)
    for sanitizer in ("thread", "address,undefined"):
        binary = pathlib.Path(folder) / "probe"
        subprocess.run(["xcrun", "clang++", "-std=c++14", "-Wall", "-Wextra", "-Werror", "-g",
                        f"-fsanitize={sanitizer}", f"-I{ENGINE / 'src/audio'}", f"-I{ENGINE / 'src'}",
                        str(source), "-o", str(binary)], check=True)
        subprocess.run([str(binary)], check=True, timeout=60)
