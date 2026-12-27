#ifndef FG_ARCHIVE_READER_H
#define FG_ARCHIVE_READER_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// The few calls PlayerCore needs to read .rar and .7z files. libarchive stays
// behind this header: nothing else in FGplay includes it. A build without the
// library still links; FGArchiveReaderIsAvailable() then returns false and
// every open fails with FGArchiveStatusUnavailable.

typedef struct FGArchiveReader FGArchiveReader;

typedef enum {
    FGArchiveKindRAR = 1,
    FGArchiveKindSevenZip = 2,
} FGArchiveKind;

typedef enum {
    FGArchiveStatusOK = 0,
    FGArchiveStatusEnd = 1,
    FGArchiveStatusUnavailable = -1,
    FGArchiveStatusEncrypted = -2,
    FGArchiveStatusUnsupported = -3,
    FGArchiveStatusOutOfMemory = -4,
    FGArchiveStatusDamaged = -5,
} FGArchiveStatus;

typedef enum {
    FGArchiveEntryFile = 0,
    FGArchiveEntryDirectory = 1,
    FGArchiveEntryOther = 2, // links and special files
} FGArchiveEntryType;

typedef struct {
    const char *name; // UTF-8; valid until the next call. NULL if unreadable.
    int64_t size;     // -1 when the archive does not declare it
    FGArchiveEntryType type;
    bool encrypted;
} FGArchiveEntry;

bool FGArchiveReaderIsAvailable(void);

// Opens the archive in `fileDescriptor` (a regular file, which stays owned by
// the caller). `memoryLimit` is the most the decoder may allocate for its
// dictionary; 0 means no limit.
FGArchiveStatus FGArchiveReaderOpen(
    int fileDescriptor, FGArchiveKind kind, uint64_t memoryLimit, FGArchiveReader **reader);

// Advances to the next entry. Unread data of the previous one is skipped.
FGArchiveStatus FGArchiveReaderNext(FGArchiveReader *reader, FGArchiveEntry *entry);

// Reads data of the current entry. Returns the bytes stored in `buffer`, 0 at
// the end of the entry (its checksum has been verified by then), or a negative
// FGArchiveStatus.
int64_t FGArchiveReaderRead(FGArchiveReader *reader, void *buffer, size_t capacity);

// The library's own words for the last failure, for diagnostics only.
const char *FGArchiveReaderErrorText(FGArchiveReader *reader);

void FGArchiveReaderClose(FGArchiveReader *reader);

#ifdef __cplusplus
}
#endif

#endif
