#include "FGArchiveReader.h"

#include <stdlib.h>

#if FGPLAY_LIBARCHIVE

#include <archive.h>
#include <archive_entry.h>
#include <dispatch/dispatch.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <xlocale.h>

#include "FGArchiveMemoryLimit.h"

struct FGArchiveReader {
    struct archive *archive;
    uint64_t memoryLimit;
    bool entryFinished;
    char errorText[256];
};

// libarchive converts names to the thread's character set. Apps run in the "C"
// locale, where every accented letter would be lost, so each call runs with a
// UTF-8 character type and restores the caller's locale afterwards.
static locale_t FGArchiveUTF8Locale(void) {
    static locale_t utf8;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        utf8 = newlocale(LC_CTYPE_MASK, "UTF-8", NULL);
        if (utf8 == NULL) utf8 = newlocale(LC_CTYPE_MASK, "en_US.UTF-8", NULL);
    });
    return utf8;
}

static locale_t FGArchiveEnter(const FGArchiveReader *reader) {
    FGArchiveSetMemoryLimit(reader->memoryLimit);
    locale_t utf8 = FGArchiveUTF8Locale();
    return utf8 != NULL ? uselocale(utf8) : NULL;
}

static void FGArchiveLeave(locale_t previous) {
    if (previous != NULL) uselocale(previous);
    FGArchiveSetMemoryLimit(0);
}

static bool FGArchiveMentions(const char *text, const char *word) {
    return strcasestr(text, word) != NULL;
}

// libarchive reports most problems with one error number, so the words of its
// message decide which of our cases applies.
static FGArchiveStatus FGArchiveFailure(FGArchiveReader *reader) {
    const char *text = archive_error_string(reader->archive);
    int code = archive_errno(reader->archive);
    snprintf(reader->errorText, sizeof(reader->errorText), "%s", text != NULL ? text : "");
    text = reader->errorText;
    if (FGArchiveMemoryLimitWasReached() || code == ENOMEM || FGArchiveMentions(text, "out of memory")
        || FGArchiveMentions(text, "allocate")) {
        return FGArchiveStatusOutOfMemory;
    }
    if (FGArchiveMentions(text, "encrypt") || FGArchiveMentions(text, "decrypt")
        || FGArchiveMentions(text, "passphrase")) {
        return FGArchiveStatusEncrypted;
    }
    if (FGArchiveMentions(text, "support") || FGArchiveMentions(text, "unavailable")
        || FGArchiveMentions(text, "unknown compression")) {
        return FGArchiveStatusUnsupported;
    }
    return FGArchiveStatusDamaged;
}

bool FGArchiveReaderIsAvailable(void) {
    return true;
}

FGArchiveStatus FGArchiveReaderOpen(
    int fileDescriptor, FGArchiveKind kind, uint64_t memoryLimit, FGArchiveReader **result
) {
    *result = NULL;
    FGArchiveReader *reader = calloc(1, sizeof(FGArchiveReader));
    if (reader == NULL) return FGArchiveStatusOutOfMemory;
    reader->memoryLimit = memoryLimit;
    reader->archive = archive_read_new();
    if (reader->archive == NULL) {
        free(reader);
        return FGArchiveStatusOutOfMemory;
    }
    locale_t previous = FGArchiveEnter(reader);
    int code = ARCHIVE_OK;
    // Only the asked format is registered: a file can never be handed to one
    // of the other parsers of the library.
    if (kind == FGArchiveKindRAR) {
        code = archive_read_support_format_rar(reader->archive);
        if (code >= ARCHIVE_WARN) code = archive_read_support_format_rar5(reader->archive);
    } else {
        code = archive_read_support_format_7zip(reader->archive);
    }
    if (code >= ARCHIVE_WARN) {
        code = archive_read_open_fd(reader->archive, fileDescriptor, 256 * 1024);
    }
    FGArchiveStatus status = FGArchiveStatusOK;
    if (code < ARCHIVE_WARN) {
        status = FGArchiveFailure(reader);
        archive_read_free(reader->archive);
        free(reader);
    } else {
        *result = reader;
    }
    FGArchiveLeave(previous);
    return status;
}

FGArchiveStatus FGArchiveReaderNext(FGArchiveReader *reader, FGArchiveEntry *entry) {
    memset(entry, 0, sizeof(*entry));
    reader->entryFinished = false;
    locale_t previous = FGArchiveEnter(reader);
    struct archive_entry *current = NULL;
    int code = archive_read_next_header(reader->archive, &current);
    FGArchiveStatus status = FGArchiveStatusOK;
    if (code == ARCHIVE_EOF) {
        status = FGArchiveStatusEnd;
    } else if (code < ARCHIVE_WARN || current == NULL) {
        status = FGArchiveFailure(reader);
    } else {
        entry->name = archive_entry_pathname(current);
        if (entry->name == NULL) entry->name = archive_entry_pathname_utf8(current);
        entry->size = archive_entry_size_is_set(current) ? archive_entry_size(current) : -1;
        entry->encrypted = archive_entry_is_encrypted(current);
        if (archive_entry_hardlink(current) != NULL || archive_entry_symlink(current) != NULL) {
            entry->type = FGArchiveEntryOther;
        } else if (archive_entry_filetype(current) == AE_IFDIR) {
            entry->type = FGArchiveEntryDirectory;
        } else if (archive_entry_filetype(current) == AE_IFREG) {
            entry->type = FGArchiveEntryFile;
        } else {
            entry->type = FGArchiveEntryOther;
        }
    }
    FGArchiveLeave(previous);
    return status;
}

int64_t FGArchiveReaderRead(FGArchiveReader *reader, void *buffer, size_t capacity) {
    if (reader->entryFinished) return 0;
    locale_t previous = FGArchiveEnter(reader);
    // Warnings count as failures: a bad checksum is reported as one.
    la_ssize_t count = archive_read_data(reader->archive, buffer, capacity);
    int64_t result = count >= 0 ? (int64_t)count : (int64_t)FGArchiveFailure(reader);
    // It fills the buffer unless the file ends. Asking again after the end
    // makes the RAR 5 reader take whatever follows for more of this file when
    // its last block was empty.
    reader->entryFinished = count >= 0 && (size_t)count < capacity;
    FGArchiveLeave(previous);
    return result;
}

const char *FGArchiveReaderErrorText(FGArchiveReader *reader) {
    return reader != NULL ? reader->errorText : "";
}

void FGArchiveReaderClose(FGArchiveReader *reader) {
    if (reader == NULL) return;
    archive_read_free(reader->archive);
    free(reader);
}

#else // The library is not part of this build.

struct FGArchiveReader {
    int unused;
};

bool FGArchiveReaderIsAvailable(void) {
    return false;
}

FGArchiveStatus FGArchiveReaderOpen(
    int fileDescriptor, FGArchiveKind kind, uint64_t memoryLimit, FGArchiveReader **reader
) {
    (void)fileDescriptor;
    (void)kind;
    (void)memoryLimit;
    *reader = NULL;
    return FGArchiveStatusUnavailable;
}

FGArchiveStatus FGArchiveReaderNext(FGArchiveReader *reader, FGArchiveEntry *entry) {
    (void)reader;
    (void)entry;
    return FGArchiveStatusUnavailable;
}

int64_t FGArchiveReaderRead(FGArchiveReader *reader, void *buffer, size_t capacity) {
    (void)reader;
    (void)buffer;
    (void)capacity;
    return FGArchiveStatusUnavailable;
}

const char *FGArchiveReaderErrorText(FGArchiveReader *reader) {
    (void)reader;
    return "";
}

void FGArchiveReaderClose(FGArchiveReader *reader) {
    (void)reader;
}

#endif
