// Experimental host boundary. This restores cwd after a session; it does not
// make process-wide chdir safe for concurrent relative I/O in other threads.
#pragma once
#include <cerrno>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

class RPGMRHostDirectory {
    enum class State { empty, captured, restored, failed };
    State state_ = State::empty;
    int fd_ = -1;
    int error_ = 0;
    struct stat identity_{};

    bool fail(int error) noexcept {
        error_ = error;
        state_ = State::failed;
        return false;
    }

public:
    RPGMRHostDirectory() = default;
    RPGMRHostDirectory(const RPGMRHostDirectory &) = delete;
    RPGMRHostDirectory &operator=(const RPGMRHostDirectory &) = delete;

    // Explicitly called after selection but BEFORE SDL initialization and the
    // first game/config chdir. Never overwrite the host baseline with a game.
    bool capture() noexcept {
        if (state_ == State::captured) return true;
        if (state_ == State::failed) return false;
        if (state_ != State::empty) { error_ = EALREADY; return false; }
        int opened;
        do { opened = open(".", O_RDONLY | O_DIRECTORY | O_CLOEXEC); }
        while (opened < 0 && errno == EINTR);
        if (opened < 0) return fail(errno);
        if (opened < 3) {
            // Do not leave a directory in a standard FD that began closed.
            int reserved;
            do { reserved = fcntl(opened, F_DUPFD_CLOEXEC, 3); }
            while (reserved < 0 && errno == EINTR);
            const int savedError = errno;
            close(opened);
            if (reserved < 0) return fail(savedError);
            opened = reserved;
        }
        fd_ = opened;
        if (fstat(fd_, &identity_) != 0) {
            const int savedError = errno;
            close(fd_); fd_ = -1;
            return fail(savedError);
        }
        state_ = State::captured;
        return true;
    }

    // Caller must prove both RGSS and the VM's native workers are quiescent.
    // A quarantined live VM must retain its cwd, even if the RGSS wrapper ended.
    bool restore(bool quiescent) noexcept {
        if (state_ == State::empty || state_ == State::restored) return true;
        if (state_ == State::failed) return false;
        if (!quiescent) { error_ = EBUSY; return false; }
        struct stat current{};
        if (fstat(fd_, &current) != 0) {
            const int savedError = errno;
            if (savedError == EBADF) fd_ = -1;
            return fail(savedError);
        }
        if (!S_ISDIR(current.st_mode) || current.st_dev != identity_.st_dev ||
            current.st_ino != identity_.st_ino) {
            // The original descriptor was closed/replaced. Do not close its
            // new owner's FD from the destructor after refusing restoration.
            fd_ = -1;
            return fail(ESTALE);
        }
        int result;
        do { result = fchdir(fd_); } while (result < 0 && errno == EINTR);
        if (result < 0) return fail(errno);
        close(fd_);
        fd_ = -1;
        error_ = 0;
        state_ = State::restored;
        return true;
    }

    int error() const noexcept { return error_; }

    // Never change process cwd from an unwinding destructor: a failed native
    // session may still own workers. Only the coordinated boundary restores it.
    ~RPGMRHostDirectory() {
        if (fd_ < 0) return;
        struct stat current{};
        // Also preserve a replacement FD on native failure paths that never
        // reached restore. This detects sequential replacement; ownership of
        // this private FD still excludes concurrent external close/reuse.
        if (fstat(fd_, &current) == 0 && S_ISDIR(current.st_mode) &&
            current.st_dev == identity_.st_dev &&
            current.st_ino == identity_.st_ino)
            close(fd_);
    }
};
