#ifndef RPGMR_SCRIPT_ARCHIVE_H
#define RPGMR_SCRIPT_ARCHIVE_H

#include <climits>
#include <cstring>
#include <string>
#include <vector>
#include <zlib.h>

// Include after binding-util.h. Ruby callbacks have only trivial locals;
// native preparation owns its buffers outside every rb_protect frame.
namespace RPGMRScriptArchive {

struct Source {
    std::string name;
    std::string source;
    std::vector<std::string> normalizations;
};

struct Entry {
    VALUE archive;
    long index;
    int sourceColumn;
    VALUE name;
    VALUE source;
};

static VALUE entryProtected(VALUE opaque) {
    Entry *entry = reinterpret_cast<Entry *>(opaque);
    if (!RB_TYPE_P(entry->archive, RUBY_T_ARRAY))
        rb_raise(rb_eTypeError, "Script archive must be an Array");
    VALUE row = rb_ary_entry(entry->archive, entry->index);
    if (!RB_TYPE_P(row, RUBY_T_ARRAY))
        rb_raise(rb_eTypeError, "Script %ld must be an Array", entry->index);
    VALUE name = rb_ary_entry(row, 1);
    VALUE source = rb_ary_entry(row, entry->sourceColumn);
    if (!RB_TYPE_P(name, RUBY_T_STRING))
        rb_raise(rb_eTypeError, "Script %ld name must be a String", entry->index);
    if (!RB_TYPE_P(source, RUBY_T_STRING))
        rb_raise(rb_eTypeError, "Script %ld %s source must be a String", entry->index,
                 entry->sourceColumn == 2 ? "compressed" : "decoded");
    if (std::memchr(RSTRING_PTR(name), '\0', RSTRING_LEN(name)))
        rb_raise(rb_eArgError, "Script %ld name contains a NUL byte", entry->index);
    entry->name = name;
    entry->source = source;
    return Qnil;
}

static int readEntry(Entry &entry) {
    int state = 0;
    rb_protect(entryProtected, reinterpret_cast<VALUE>(&entry), &state);
    return state;
}

static VALUE validateProtected(VALUE archive) {
    if (!RB_TYPE_P(archive, RUBY_T_ARRAY))
        rb_raise(rb_eTypeError, "Script archive must be an Array");
    for (long index = 0; index < RARRAY_LEN(archive); ++index) {
        Entry entry = {archive, index, 2, Qnil, Qnil};
        entryProtected(reinterpret_cast<VALUE>(&entry));
    }
    return Qnil;
}

static int validate(VALUE archive) {
    int state = 0;
    rb_protect(validateProtected, archive, &state);
    return state;
}

static VALUE preparationErrorProtected(VALUE opaque) {
    const char *message = reinterpret_cast<const char *>(opaque);
    rb_raise(rb_eRuntimeError, "Failed to prepare script archive: %s", message);
    return Qnil;
}

static void preparationError(const char *message) {
    int state = 0;
    rb_protect(preparationErrorProtected, reinterpret_cast<VALUE>(message), &state);
    // The caller returns normally so native owners/catch frames unwind, and
    // the binding's existing exception reporter consumes Ruby's pending error.
}

struct InflateStream {
    z_stream stream;
    int initialized;
    InflateStream() : stream(), initialized(inflateInit(&stream)) {}
    ~InflateStream() { if (initialized == Z_OK) inflateEnd(&stream); }
    InflateStream(const InflateStream &) = delete;
    InflateStream &operator=(const InflateStream &) = delete;
};

// Native only: no Ruby allocations/raises while zlib owns a stream or while
// std::string owns output. A truncated input cannot trigger endless resizing.
static std::string decode(const char *bytes, size_t length, long index) {
    InflateStream inflater;
    if (inflater.initialized != Z_OK)
        throw Exception(Exception::MKXPError,
                        "Unable to initialize decoder for script %ld (zlib %d)",
                        index, inflater.initialized);
    std::string decoded;
    size_t supplied = 0;
    unsigned char buffer[4096];
    for (;;) {
        if (!inflater.stream.avail_in && supplied < length) {
            const size_t remaining = length - supplied;
            const uInt chunk = remaining > UINT_MAX ? UINT_MAX : static_cast<uInt>(remaining);
            inflater.stream.next_in = reinterpret_cast<Bytef *>(
                const_cast<char *>(bytes + supplied));
            inflater.stream.avail_in = chunk;
            supplied += chunk;
        }
        inflater.stream.next_out = buffer;
        inflater.stream.avail_out = sizeof(buffer);
        const uInt inputBefore = inflater.stream.avail_in;
        const int result = inflate(&inflater.stream, Z_NO_FLUSH);
        const size_t produced = sizeof(buffer) - inflater.stream.avail_out;
        if (produced > static_cast<size_t>(LONG_MAX) - decoded.size())
            throw Exception(Exception::MKXPError, "Decoded script %ld exceeds Ruby's size limit", index);
        decoded.append(reinterpret_cast<const char *>(buffer), produced);
        if (result == Z_STREAM_END)
            return decoded;
        if (result != Z_OK ||
            (!produced && inputBefore == inflater.stream.avail_in))
            throw Exception(Exception::MKXPError, "Error decoding script %ld (zlib %d)", index, result);
    }
}

using StringConstructor = VALUE (*)(const char *, long);
struct Publication {
    VALUE archive;
    VALUE prepared;
    std::vector<Source> *sources;
    StringConstructor makeString;
    long index;
};

static VALUE preparePublicationProtected(VALUE opaque) {
    Publication *call = reinterpret_cast<Publication *>(opaque);
    if (!RB_TYPE_P(call->archive, RUBY_T_ARRAY) ||
        call->sources->size() != static_cast<size_t>(RARRAY_LEN(call->archive)))
        rb_raise(rb_eArgError, "Script archive changed during preparation");
    const long count = RARRAY_LEN(call->archive);
    // Duplicate rows before changing them; retain IDs and extra metadata.
    VALUE prepared = rb_ary_dup(call->archive);
    for (long i = 0; i < count; ++i) {
        Entry entry = {call->archive, i, 2, Qnil, Qnil};
        entryProtected(reinterpret_cast<VALUE>(&entry));
        VALUE row = rb_ary_dup(rb_ary_entry(call->archive, i));
        rb_ary_store(prepared, i, row);
    }
    return prepared;
}

static VALUE publishRowProtected(VALUE opaque) {
    Publication *call = reinterpret_cast<Publication *>(opaque);
    const Source *source = &(*call->sources)[static_cast<size_t>(call->index)];
    if (source->source.size() > static_cast<size_t>(LONG_MAX))
        rb_raise(rb_eArgError, "Decoded script %ld exceeds Ruby's size limit", call->index);
    VALUE row = rb_ary_entry(call->prepared, call->index);
    if (!RB_TYPE_P(row, RUBY_T_ARRAY))
        rb_raise(rb_eTypeError, "Script %ld changed during publication", call->index);
    VALUE decoded = call->makeString(source->source.data(),
                                     static_cast<long>(source->source.size()));
    rb_ary_store(row, 3, decoded);
    return Qnil;
}

static VALUE publishGlobalProtected(VALUE opaque) {
    Publication *call = reinterpret_cast<Publication *>(opaque);
    // A trace_var handler can raise here, but sees a complete archive. There
    // is no promise to undo side effects of a user-defined trace handler.
    rb_gv_set("$RGSS_SCRIPTS", call->prepared);
    return call->prepared;
}

// Consumes prepared source bytes as they are copied into Ruby. This avoids
// retaining a second full decoded archive, while names/normalizations remain
// available for diagnostics. On error the caller discards this native list.
static VALUE publish(VALUE archive, std::vector<Source> &sources,
                     StringConstructor makeString, int *state) {
    Publication call = {archive, Qnil, &sources, makeString, 0};
    call.prepared = rb_protect(preparePublicationProtected,
                               reinterpret_cast<VALUE>(&call), state);
    if (*state)
        return Qnil;
    for (size_t i = 0; i < sources.size(); ++i) {
        call.index = static_cast<long>(i);
        rb_protect(publishRowProtected, reinterpret_cast<VALUE>(&call), state);
        if (*state)
            return Qnil;
        // Native destruction happens after the protected Ruby frame returned.
        std::string().swap(sources[i].source);
    }
    return rb_protect(publishGlobalProtected, reinterpret_cast<VALUE>(&call), state);
}

} // namespace RPGMRScriptArchive
#endif
