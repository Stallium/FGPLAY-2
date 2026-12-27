#ifndef RPGMR_SCRIPT_EVALUATION_H
#define RPGMR_SCRIPT_EVALUATION_H

#include <cstddef>
#include <climits>

// Include after binding-util.h. All native strings/containers stay in the
// caller's frame. Ruby may longjmp only across this callback's trivial locals.
namespace RPGMRRubyScriptEvaluation {

using StringConstructor = VALUE (*)(const char *, long);

struct Call {
    VALUE receiver;
    VALUE source;
    VALUE filename;
    const char *sourceBytes;
    size_t sourceLength;
    const char *filenameBytes;
    size_t filenameLength;
    StringConstructor makeString;
};

static VALUE evaluateProtected(VALUE opaque) {
    Call *call = reinterpret_cast<Call *>(opaque);
    if (call->sourceLength > static_cast<size_t>(LONG_MAX) ||
        call->filenameLength > static_cast<size_t>(LONG_MAX))
        rb_raise(rb_eArgError, "Script source or filename exceeds Ruby's size limit");

    VALUE arguments[3] = {call->source, Qnil, call->filename};
    if (call->sourceBytes)
        arguments[0] = call->makeString(call->sourceBytes,
                                       static_cast<long>(call->sourceLength));
    if (call->filenameBytes)
        arguments[2] = call->makeString(call->filenameBytes,
                                       static_cast<long>(call->filenameLength));
    return rb_funcall2(call->receiver, rb_intern("eval"), 3, arguments);
}

static VALUE evaluate(Call &call, int *state) {
    int ignoredState = 0;
    return rb_protect(evaluateProtected, reinterpret_cast<VALUE>(&call),
                      state ? state : &ignoredState);
}

static VALUE values(VALUE receiver, VALUE source, VALUE filename, int *state) {
    Call call = {receiver, source, filename, nullptr, 0, nullptr, 0, nullptr};
    return evaluate(call, state);
}

// makeString preserves the caller's existing encoding policy. The buffers
// must stay valid until this synchronous call returns; even empty buffers
// must use a non-null pointer. It performs Ruby operations only, never C++
// allocation/throw. Native binding callbacks invoked by eval retain their
// own exception-handling contract.
static VALUE bytes(VALUE receiver, const char *source, size_t sourceLength,
                   const char *filename, size_t filenameLength,
                   StringConstructor makeString, int *state) {
    Call call = {receiver, Qnil, Qnil, source, sourceLength,
                 filename, filenameLength, makeString};
    return evaluate(call, state);
}

static VALUE named(VALUE receiver, VALUE source, const char *filename,
                   size_t filenameLength, StringConstructor makeString,
                   int *state) {
    Call call = {receiver, source, Qnil, nullptr, 0,
                 filename, filenameLength, makeString};
    return evaluate(call, state);
}

static VALUE missingFileProtected(VALUE opaque) {
    const char *filename = reinterpret_cast<const char *>(opaque);
    rb_raise(rb_eLoadError, "Unable to open configured script '%s'", filename);
    return Qnil;
}

static int missingFile(const char *filename) {
    int state = 0;
    rb_protect(missingFileProtected, reinterpret_cast<VALUE>(filename), &state);
    return state;
}

} // namespace RPGMRRubyScriptEvaluation
#endif
