#include "session-streams.h"
#include <cerrno>
#include <fcntl.h>
#include <poll.h>
#include <system_error>
#include <unistd.h>

namespace {
void closeOwned(int &fd) noexcept {
    // Do not retry close after EINTR: a concurrent open may reuse the number.
    if (fd >= 0) { close(fd); fd = -1; }
}
bool promote(int &fd) {
    if (fd < 0) return false;
    if (fd < 3) {
        const int higher = fcntl(fd, F_DUPFD_CLOEXEC, 3);
        if (higher < 0) return false;
        closeOwned(fd);
        fd = higher;
    }
    return fcntl(fd, F_SETFD, FD_CLOEXEC) != -1;
}
}

RPGMRSessionStreams::~RPGMRSessionStreams() { finish(); }

bool RPGMRSessionStreams::open(Sink sink) {
    if (attempted_) { error_ = EALREADY; return false; }
    attempted_ = true;
    sink_ = sink;
    descriptors_[0] = ::open("/dev/null", O_RDONLY | O_CLOEXEC);
    if (!promote(descriptors_[0])) { error_ = errno; finish(); return false; }
    for (int i = 0; i < 2; ++i) {
        int pair[2];
        if (pipe(pair)) { error_ = errno; finish(); return false; }
        readers_[i] = pair[0]; descriptors_[i + 1] = pair[1];
        if (!promote(readers_[i]) || !promote(descriptors_[i + 1]) ||
            fcntl(readers_[i], F_SETFL, O_NONBLOCK) == -1) {
            error_ = errno; finish(); return false;
        }
    }
    try { worker_ = std::thread(&RPGMRSessionStreams::drain, this); }
    catch (const std::system_error &e) {
        error_ = e.code().value(); finish(); return false;
    } catch (...) {
        error_ = ENOMEM; finish(); return false;
    }
    return true;
}

void RPGMRSessionStreams::transfer() noexcept {
    for (int &fd : descriptors_) fd = -1;
}

void RPGMRSessionStreams::finish() noexcept {
    // Only still-owned handles: transferred descriptors may already be closed
    // and reused by an unrelated host operation.
    for (int &fd : descriptors_) closeOwned(fd);
    stop_.store(true, std::memory_order_release);
    if (worker_.joinable()) worker_.join();
    for (int &fd : readers_) closeOwned(fd);
}

void RPGMRSessionStreams::drain() noexcept {
    constexpr size_t budget = 2 * 1024 * 1024;
    size_t delivered = 0;
    bool notified = false;
    pollfd fds[2] = {{readers_[0], POLLIN, 0}, {readers_[1], POLLIN, 0}};
    char bytes[4096];
    for (;;) {
        const bool stopping = stop_.load(std::memory_order_acquire);
        int rc;
        do { rc = poll(fds, 2, stopping ? 0 : 16); }
        while (rc < 0 && errno == EINTR && !stop_.load(std::memory_order_acquire));
        if (rc < 0) break;
        if (!rc && stopping) break;
        for (int i = 0; i < 2; ++i) {
            if (fds[i].fd < 0 || !(fds[i].revents & (POLLIN | POLLHUP | POLLERR | POLLNVAL))) continue;
            // A bounded burst preserves fairness when one game floods stdout.
            for (int n = 0; n < 16; ++n) {
                const ssize_t size = read(fds[i].fd, bytes, sizeof(bytes));
                if (size > 0) {
                    const size_t available = budget - delivered;
                    const size_t count = static_cast<size_t>(size) < available ? size : available;
                    if (count && sink_) sink_(i + 1, bytes, count);
                    delivered += count;
                    if (static_cast<size_t>(size) > count && !notified) {
                        static const char message[] = "ruby_stdio_truncated limit_bytes=2097152";
                        if (sink_) sink_(2, message, sizeof(message) - 1);
                        notified = true;
                    }
                    continue;
                }
                if (!size || (errno != EINTR && errno != EAGAIN)) fds[i].fd = -1;
                if (size < 0 && errno == EINTR) continue;
                break;
            }
        }
        if (fds[0].fd < 0 && fds[1].fd < 0) break;
        // finish follows private STDIO destruction. Bound work even if an
        // unknown leaked writer survives a failed caller contract; no hang.
        if (stopping) break;
    }
}
