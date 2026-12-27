#pragma once
#include <atomic>
#include <cstddef>
#include <thread>

// Permanent-host diagnostic pipes. Neither worker nor sink may retain pointers
// into a Ruby image. The caller pins this object if a VM cannot be retired.
class RPGMRSessionStreams final {
public:
    using Sink = void (*)(int stream, const char *bytes, size_t size);
    RPGMRSessionStreams() = default;
    ~RPGMRSessionStreams();
    RPGMRSessionStreams(const RPGMRSessionStreams &) = delete;
    RPGMRSessionStreams &operator=(const RPGMRSessionStreams &) = delete;
    bool open(Sink sink);
    const int *descriptors() const noexcept { return descriptors_; }
    // Call immediately after runtime.streamsTransferred() becomes true, also
    // on begin failure. After transfer only the private runtime closes writers.
    void transfer() noexcept;
    // Call after runtime destroys private STDIO. Joins before releasing reads.
    void finish() noexcept;
    int error() const noexcept { return error_; }
private:
    int descriptors_[3] = {-1, -1, -1};
    int readers_[2] = {-1, -1};
    Sink sink_ = nullptr;
    int error_ = 0;
    bool attempted_ = false;
    std::atomic<bool> stop_{false};
    std::thread worker_;
    void drain() noexcept;
};
