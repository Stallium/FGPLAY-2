/*
** save-file.h
**
** Files that save_data / load_data reach by their path on disk.
** The same file is used by the macOS and the iOS engines.
*/

#ifndef SAVE_FILE_H
#define SAVE_FILE_H

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <unistd.h>

#include <string>

namespace SaveFile {

/* 0, or the errno of the first problem. */
inline int writeAndClose(int fd, const char *data, size_t length) {
    int error = 0;
    while (length > 0 && !error) {
        const ssize_t written = write(fd, data, length);
        if (written > 0) {
            data += written;
            length -= static_cast<size_t>(written);
        } else if (written == 0) {
            error = EIO;
        } else if (errno != EINTR) {
            error = errno;
        }
    }
    if (!error && fsync(fd) != 0 && errno == EIO)
        error = EIO;
    if (close(fd) != 0 && !error)
        error = errno;
    return error;
}

inline int writeInPlace(const std::string &path, const char *data, size_t length) {
    const int fd = open(path.c_str(), O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0666);
    return fd < 0 ? errno : writeAndClose(fd, data, length);
}

/* Writes a file whose previous contents are only given up once the new ones
   are complete: they go to a hidden file beside it, which then takes its
   name. Returns 0 or an errno. */
inline int replace(const char *name, const char *data, size_t length) {
    std::string path = name;
    struct stat existing;
    bool exists = lstat(path.c_str(), &existing) == 0;
    if (exists && S_ISLNK(existing.st_mode)) {
        /* The link stays; the file it names is the one to replace. */
        char resolved[PATH_MAX];
        if (!realpath(path.c_str(), resolved))
            return writeInPlace(path, data, length);
        path = resolved;
        exists = lstat(path.c_str(), &existing) == 0;
    }
    if (exists && !S_ISREG(existing.st_mode))
        return writeInPlace(path, data, length);
    if (exists && access(path.c_str(), W_OK) != 0)
        return errno;

    const size_t slash = path.rfind('/');
    const size_t start = slash == std::string::npos ? 0 : slash + 1;
    const std::string unfinished =
        path.substr(0, start) + "." + path.substr(start) + ".fgplay-tmp";
    const int fd = open(unfinished.c_str(),
                        O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC,
                        exists ? existing.st_mode & 0777 : 0666);
    if (fd < 0) {
        /* The folder takes no new files, or the longer name does not fit. */
        const int error = errno;
        if (error == EACCES || error == EPERM || error == ELOOP || error == ENAMETOOLONG)
            return writeInPlace(path, data, length);
        return error;
    }
    int error = writeAndClose(fd, data, length);
    if (!error && rename(unfinished.c_str(), path.c_str()) != 0)
        error = errno;
    if (error)
        unlink(unfinished.c_str());
    return error;
}

/* An absolute path that names a file on disk. The game's own folders and
   archives are searched by the engine. */
inline bool isOnDisk(const char *path) {
    struct stat info;
    return path[0] == '/' && stat(path, &info) == 0 && S_ISREG(info.st_mode);
}

/* Returns 0 or an errno. */
inline int read(const char *path, std::string &contents) {
    const int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0)
        return errno;
    int error = 0;
    char buffer[65536];
    while (true) {
        const ssize_t count = ::read(fd, buffer, sizeof(buffer));
        if (count > 0) {
            contents.append(buffer, static_cast<size_t>(count));
        } else if (count == 0) {
            break;
        } else if (errno != EINTR) {
            error = errno;
            break;
        }
    }
    close(fd);
    return error;
}

} // namespace SaveFile

#endif // SAVE_FILE_H
