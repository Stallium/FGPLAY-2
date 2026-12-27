#ifndef RPGMR_EXCEPTION_REPORT_H
#define RPGMR_EXCEPTION_REPORT_H

#include <string>
#define RPGMR_EXCEPTION_REPORT_API 2

// Include after binding-util.h (which supplies the MRI 1.8 API aliases).
// Game code can override every formatter, including Exception#backtrace.
// Keep Ruby calls behind rb_protect and C++ objects outside its callbacks:
// Ruby's longjmp does not run C++ destructors.
namespace RPGMRRubyExceptionReport {

static VALUE pendingError() {
#if RAPI_MAJOR == 1 && RAPI_MINOR == 8
    return ruby_errinfo;
#else
    return rb_errinfo();
#endif
}

static void restoreError(VALUE error) {
#if RAPI_MAJOR == 1 && RAPI_MINOR == 8
    // The compatibility alias rb_gv_set("$!", error) invokes trace_var hooks
    // supplied by the game, which could themselves raise outside our guard.
    // Restore the already-valid VM error directly, as the native setter does.
    ruby_errinfo = error;
#else
    rb_set_errinfo(error);
#endif
}

struct Call {
    VALUE receiver;
    const char *method;
    int argc;
    VALUE argument;
    bool requirePublicMethod;
};

static VALUE invoke(VALUE opaque) {
    Call *call = reinterpret_cast<Call *>(opaque);
    ID method = rb_intern(call->method);
    if (call->requirePublicMethod && !rb_respond_to(call->receiver, method))
        return Qnil;
    if (call->argc == 0)
        return rb_funcall(call->receiver, method, 0);
    return rb_funcall(call->receiver, method, 1, call->argument);
}

static VALUE tryCall(VALUE receiver, const char *method, int argc = 0,
                     VALUE argument = Qnil, bool requirePublicMethod = true) {
    VALUE originalError = pendingError();
    Call call = {receiver, method, argc, argument, requirePublicMethod};
    int state = 0;
    VALUE value = rb_protect(invoke, reinterpret_cast<VALUE>(&call), &state);
    restoreError(originalError);
    return state ? Qnil : value;
}

static bool nonemptyString(VALUE value) {
    return TYPE(value) == T_STRING && RSTRING_LEN(value) > 0;
}

static VALUE detail(VALUE exc, VALUE report) {
    // Essentials EventScriptError may initialize Exception with nil and keep
    // the useful text separately. Do not replace that text with the class name.
    VALUE text = rb_iv_get(exc, "@event_message");
    if (nonemptyString(text)) return text;
    text = tryCall(exc, "event_message");
    if (nonemptyString(text)) return text;
    // Top-level Essentials helpers are private Object methods. Calling them
    // directly avoids a process-visible temporary global and eval source.
    text = tryCall(Qnil, "pbGetExceptionMessage", 1, exc, false);
    if (nonemptyString(text)) return text;
    // MRI 3.1 full_message accepts keyword options, zero positional arguments.
    // Legacy/custom implementations that reject this call fall through safely.
    VALUE fullMessage = tryCall(exc, "full_message");
    if (nonemptyString(fullMessage)) rb_ary_store(report, 3, fullMessage);
    // full_message includes terminal formatting, locations and backtrace.
    // Preserve it for the log; a dialog needs the actual exception message.
    text = tryCall(exc, "message");
    if (nonemptyString(text)) return text;
    text = tryCall(exc, "to_s");
    if (nonemptyString(text)) return text;
    if (nonemptyString(fullMessage)) {
        rb_ary_store(report, 4, Qtrue);
        return fullMessage;
    }
    return rb_str_new2("Exception details are unavailable.");
}

static VALUE collectProtected(VALUE exc) {
    VALUE report = rb_ary_new2(5);
    rb_ary_push(report, rb_class_path(rb_obj_class(exc)));
    rb_ary_push(report, Qnil);
    VALUE lines = rb_ary_new();
    rb_ary_push(report, lines);
    rb_ary_push(report, Qnil);
    rb_ary_push(report, Qfalse);
    rb_ary_store(report, 1, detail(exc, report));
    VALUE backtrace = tryCall(exc, "backtrace");
    if (TYPE(backtrace) == T_ARRAY) {
        for (long i = 0; i < RARRAY_LEN(backtrace); ++i) {
            VALUE line = rb_ary_entry(backtrace, i);
            if (TYPE(line) == T_STRING) rb_ary_push(lines, line);
        }
    }
    return report;
}

// Returns [class name, dialog detail, string-only backtrace, optional full log,
// detail-is-full-fallback], or nil. Essentials details omit the full log.
// The original pending exception survives failed formatter methods.
static VALUE collect(VALUE exc, int *state) {
    VALUE originalError = pendingError();
    VALUE report = rb_protect(collectProtected, exc, state);
    restoreError(originalError);
    return *state ? Qnil : report;
}

// Native copies only. Call outside rb_protect callbacks; these functions never
// invoke Ruby or mutate its frozen/shared strings. Keep terminal controls out
// of UIKit alerts while leaving the original full diagnostic in the log.
static std::string plainText(const std::string &text) {
    std::string result;
    for (size_t i = 0; i < text.size();) {
        const unsigned char byte = static_cast<unsigned char>(text[i]);
        if (byte == 0x1b && i + 1 < text.size() && text[i + 1] == '[') {
            size_t end = i + 2;
            while (end < text.size() && text[end] >= 0x20 && text[end] <= 0x3f)
                ++end;
            if (end < text.size() && text[end] >= 0x40 && text[end] <= 0x7e) {
                i = end + 1;
                continue;
            }
        }
        if (byte == 0x1b && i + 1 < text.size() && text[i + 1] == ']') {
            size_t end = i + 2;
            while (end < text.size() && text[end] != '\a' &&
                   !(text[end] == '\x1b' && end + 1 < text.size() && text[end + 1] == '\\'))
                ++end;
            if (end < text.size()) {
                i = end + (text[end] == '\a' ? 1 : 2);
                continue;
            }
        }
        if (byte >= 0x20 || byte == '\n' || byte == '\r' || byte == '\t')
            result += text[i];
        ++i;
    }
    return result;
}

static std::string stringCopy(VALUE text) {
    return std::string(RSTRING_PTR(text), static_cast<size_t>(RSTRING_LEN(text)));
}

static std::string alertDetail(VALUE report) {
    VALUE detailText = rb_ary_entry(report, 1);
    std::string result = plainText(stringCopy(detailText));
    // If even message/to_s failed, use only the full diagnostic's first line.
    // Its remaining frames and cause chain stay intact in report[3].
    if (RTEST(rb_ary_entry(report, 4))) {
        result = result.substr(0, result.find('\n'));
        VALUE lines = rb_ary_entry(report, 2);
        if (RARRAY_LEN(lines) > 0) {
            const std::string prefix = plainText(stringCopy(rb_ary_entry(lines, 0))) + ": ";
            if (result.compare(0, prefix.size(), prefix) == 0)
                result.erase(0, prefix.size());
        }
        const std::string suffix = " (" + plainText(stringCopy(rb_ary_entry(report, 0))) + ")";
        if (result.size() >= suffix.size() &&
            result.compare(result.size() - suffix.size(), suffix.size(), suffix) == 0)
            result.erase(result.size() - suffix.size());
    }
    return result.empty() ? "Exception details are unavailable." : result;
}

// Safe for diagnostics emitted while C++ strings/containers are live. All
// formatter calls and report allocation happen in collect's protected frame;
// copying the validated result below never calls Ruby methods or coercions.
static std::string summary(VALUE exc, int rubyState) {
    if (!NIL_P(exc)) {
        int formatState = 0;
        VALUE report = collect(exc, &formatState);
        if (!NIL_P(report))
            return plainText(stringCopy(rb_ary_entry(report, 0))) + ": " +
                   alertDetail(report);
    }
    return "Ruby state=" + std::to_string(rubyState) +
           "; exception details are unavailable.";
}

} // namespace RPGMRRubyExceptionReport
#endif
