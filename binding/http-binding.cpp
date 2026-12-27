//
//  http-binding.cpp
//  mkxp-z
//
//  Created by ゾロアーク on 12/29/20.
//

#include <stdio.h>
#include <cerrno>
#include <cstring>
#include <exception>
#include <memory>
#include <new>

#include "util/json5pp.hpp"
#include "binding-util.h"
#if RAPI_MAJOR >= 2
#include <ruby/thread.h>
#endif

#include "net/net.h"

VALUE stringMap2hash(mkxp_net::StringMap &map) {
    VALUE ret = rb_hash_new();
    for (auto const &item : map) {
        VALUE key = rb_utf8_str_new_cstr(item.first.c_str());
        VALUE val = rb_utf8_str_new_cstr(item.second.c_str());
        rb_hash_aset(ret, key, val);
    }
    return ret;
}

bool strContainsStr(std::string &first, std::string second) {
    return first.find(second) != std::string::npos;
}

VALUE getResponseBody(mkxp_net::HTTPResponse &res) {
#if RAPI_FULL >= 190
    auto it = res.headers().find("Content-Type");
    if (it == res.headers().end())
        return rb_str_new(res.body().c_str(), res.body().length());
    
    std::string &ctype = it->second;
    
    if (strContainsStr(ctype, "text/plain")        || strContainsStr(ctype, "application/json") ||
        strContainsStr(ctype, "application/xml")   || strContainsStr(ctype, "text/html")        ||
        strContainsStr(ctype, "text/css")          || strContainsStr(ctype, "text/javascript")  ||
        strContainsStr(ctype, "application/x-sh")  || strContainsStr(ctype, "image/svg+xml")    ||
        strContainsStr(ctype, "application/x-httpd-php"))
        return rb_utf8_str_new(res.body().c_str(), res.body().length());
    
#endif
    return rb_str_new(res.body().c_str(), res.body().length());
}

VALUE formResponse(mkxp_net::HTTPResponse &res) {
    VALUE ret = rb_hash_new();
    
    rb_hash_aset(ret, ID2SYM(rb_intern("status")), INT2NUM(res.status()));
    rb_hash_aset(ret, ID2SYM(rb_intern("body")), getResponseBody(res));
    rb_hash_aset(ret, ID2SYM(rb_intern("headers")), stringMap2hash(res.headers()));
    return ret;
}

namespace {

enum class HTTPMethod { Get, Post, PostBody };

// All native owners live on the heap behind rb_ensure. Ruby raises and pending
// thread interrupts use longjmp, so C++ stack destructors cannot release them.
struct HTTPTransaction {
    std::unique_ptr<mkxp_net::HTTPRequest> request;
    std::unique_ptr<mkxp_net::HTTPResponse> response;
    mkxp_net::StringMap postData;
    std::string body;
    std::string contentType;
    std::string key;
    std::string value;
};

// Only scalars and Ruby roots on the C stack: no destructor is skipped if MRI
// jumps out of coercion, response allocation or rb_thread_call_without_gvl.
struct HTTPBindingContext {
    HTTPMethod method;
    VALUE path, data, contentType, headers, redirect;
    HTTPTransaction *transaction;
    bool failed;
    bool outOfMemory;
    RbException exceptionClass;
    char error[1024];
};

static void rememberHTTPException(HTTPBindingContext *context) noexcept {
    context->failed = true;
    context->exceptionClass = RuntimeError;
    try {
        throw;
    } catch (const Exception &error) {
        // Same class mapping as raiseRbExc, without allocating another native
        // exception whose ownership would be lost if a Ruby allocation raises.
        switch (error.type) {
            case Exception::RGSSError: context->exceptionClass = RGSS; break;
            case Exception::Reset: context->exceptionClass = Reset; break;
            case Exception::NoFileError: context->exceptionClass = ErrnoENOENT; break;
            case Exception::IOError: context->exceptionClass = IOError; break;
            case Exception::TypeError: context->exceptionClass = TypeError; break;
            case Exception::ArgumentError: context->exceptionClass = ArgumentError; break;
            case Exception::SystemExit: context->exceptionClass = SystemExit; break;
            case Exception::RuntimeError: context->exceptionClass = RuntimeError; break;
            case Exception::PHYSFSError: context->exceptionClass = PHYSFS; break;
            case Exception::SDLError: context->exceptionClass = SDL; break;
            case Exception::MKXPError: context->exceptionClass = MKXP; break;
        }
        snprintf(context->error, sizeof(context->error), "%s", error.msg.c_str());
    } catch (const std::bad_alloc &) {
        context->outOfMemory = true;
    } catch (const std::exception &error) {
        snprintf(context->error, sizeof(context->error), "HTTP request failed: %s", error.what());
    } catch (...) {
        snprintf(context->error, sizeof(context->error), "HTTP request failed: unknown native exception");
    }
}

static void copyHTTPString(std::string &copy, VALUE source, bool allowNul = false) {
    SafeStringValue(source);
    const long length = RSTRING_LEN(source);
    if (!allowNul && memchr(RSTRING_PTR(source), '\0', length))
        rb_raise(rb_eArgError, "HTTP URL, header or content type contains a NUL byte");
    copy.assign(RSTRING_PTR(source), length);
}

static void copyHTTPMap(HTTPTransaction *transaction, mkxp_net::StringMap &copy,
                        VALUE hash, bool formData = false) {
    Check_Type(hash, T_HASH);
    // Volatile keeps the array rooted on legacy MRI too (before RB_GC_GUARD).
    volatile VALUE keys = rb_funcall(hash, rb_intern("keys"), 0);
    Check_Type(keys, T_ARRAY);
    for (long i = 0; i < RARRAY_LEN(keys); ++i) {
        VALUE key = rb_ary_entry(keys, i);
        VALUE value = rb_hash_aref(hash, key);
        copyHTTPString(transaction->key, key, formData);
        copyHTTPString(transaction->value, value, formData);
        copy.emplace(transaction->key, transaction->value);
    }
}

static void *performHTTPRequest(void *opaque) noexcept {
    HTTPBindingContext *context = static_cast<HTTPBindingContext *>(opaque);
    HTTPTransaction *transaction = context->transaction;
    // No Ruby API, VALUE creation or borrowed Ruby memory below. Catch every
    // C++ exception before returning through MRI's no-GVL callback boundary.
    try {
        switch (context->method) {
            case HTTPMethod::Get:
                transaction->response.reset(new mkxp_net::HTTPResponse(transaction->request->get()));
                break;
            case HTTPMethod::Post:
                transaction->response.reset(new mkxp_net::HTTPResponse(transaction->request->post(transaction->postData)));
                break;
            case HTTPMethod::PostBody:
                transaction->response.reset(new mkxp_net::HTTPResponse(transaction->request->post(
                    transaction->body, transaction->contentType.c_str())));
                break;
        }
    } catch (...) {
        rememberHTTPException(context);
    }
    return nullptr;
}

static VALUE runHTTPTransaction(VALUE opaque) {
    HTTPBindingContext *context = reinterpret_cast<HTTPBindingContext *>(opaque);
    try {
        context->transaction = new HTTPTransaction;
        HTTPTransaction *transaction = context->transaction;
        bool followRedirects = true;
        if (context->method != HTTPMethod::PostBody)
            rb_bool_arg(context->redirect, &followRedirects);
        copyHTTPString(transaction->value, context->path);
        transaction->request.reset(new mkxp_net::HTTPRequest(transaction->value.c_str(), followRedirects));
        if (context->method == HTTPMethod::PostBody) {
            copyHTTPString(transaction->body, context->data, true);
            copyHTTPString(transaction->contentType, context->contentType);
        }
        if (context->headers != Qnil)
            copyHTTPMap(transaction, transaction->request->headers(), context->headers);
        if (context->method == HTTPMethod::Post)
            copyHTTPMap(transaction, transaction->postData, context->data, true);
#if RAPI_MAJOR >= 2
        rb_thread_call_without_gvl(performHTTPRequest, context, nullptr, nullptr);
#else
        performHTTPRequest(context);
#endif
        if (!context->failed)
            return formResponse(*transaction->response);
    } catch (...) {
        rememberHTTPException(context);
    }
    // Outside every C++ catch scope and back under the GVL. The ensured
    // transaction still owns the response even if allocating this error fails.
    if (context->outOfMemory)
        rb_memerror();
    rb_raise(getRbData()->exc[context->exceptionClass], "%s", context->error);
    return Qnil;
}

static VALUE releaseHTTPTransaction(VALUE opaque) {
    HTTPBindingContext *context = reinterpret_cast<HTTPBindingContext *>(opaque);
    delete context->transaction;
    context->transaction = nullptr;
    return Qnil;
}

static VALUE ensureHTTPTransaction(HTTPBindingContext *context) {
#if RAPI_MAJOR < 2
    return rb_ensure(RUBY_METHOD_FUNC(runHTTPTransaction), reinterpret_cast<VALUE>(context),
                     RUBY_METHOD_FUNC(releaseHTTPTransaction), reinterpret_cast<VALUE>(context));
#else
    return rb_ensure(runHTTPTransaction, reinterpret_cast<VALUE>(context),
                     releaseHTTPTransaction, reinterpret_cast<VALUE>(context));
#endif
}

} // namespace

RB_METHOD(httpGet) {
    RB_UNUSED_PARAM;
    HTTPBindingContext context = {};
    context.method = HTTPMethod::Get;
    rb_scan_args(argc, argv, "12", &context.path, &context.headers, &context.redirect);
    return ensureHTTPTransaction(&context);
}

RB_METHOD(httpPost) {
    RB_UNUSED_PARAM;
    HTTPBindingContext context = {};
    context.method = HTTPMethod::Post;
    rb_scan_args(argc, argv, "22", &context.path, &context.data, &context.headers, &context.redirect);
    return ensureHTTPTransaction(&context);
}

RB_METHOD(httpPostBody) {
    RB_UNUSED_PARAM;
    HTTPBindingContext context = {};
    context.method = HTTPMethod::PostBody;
    rb_scan_args(argc, argv, "31", &context.path, &context.data, &context.contentType, &context.headers);
    return ensureHTTPTransaction(&context);
}

VALUE json2rb(json5pp::value const &v) {
    if (v.is_null())
        return Qnil;
    
    if (v.is_number())
        return rb_float_new(v.as_number());
    
    if (v.is_string())
        return rb_utf8_str_new_cstr(v.as_string().c_str());
    
    if (v.is_boolean())
        return rb_bool_new(v.as_boolean());
    
    if (v.is_integer())
        return LL2NUM(v.as_integer());
    
    if (v.is_array()) {
        auto &a = v.as_array();
        VALUE ret = rb_ary_new();
        for (auto item : a) {
            rb_ary_push(ret, json2rb(item));
        }
        return ret;
    }
    
    if (v.is_object()) {
        auto &o = v.as_object();
        VALUE ret = rb_hash_new();
        for (auto const &pair : o) {
            rb_hash_aset(ret, rb_utf8_str_new_cstr(pair.first.c_str()), json2rb(pair.second));
        }
        return ret;
    }
    
    // This should be unreachable
    return Qnil;
}

json5pp::value rb2json(VALUE v) {
    if (v == Qnil)
        return json5pp::value(nullptr);
    
    if (RB_TYPE_P(v, RUBY_T_FLOAT))
        return json5pp::value(RFLOAT_VALUE(v));
    
    if (RB_TYPE_P(v, RUBY_T_STRING))
        return json5pp::value(RSTRING_PTR(v));
    
    if (v == Qtrue || v == Qfalse)
        return json5pp::value(RTEST(v));
    
    if (RB_TYPE_P(v, RUBY_T_FIXNUM))
        return json5pp::value(NUM2DBL(v));
    
    if (RB_TYPE_P(v, RUBY_T_ARRAY)) {
        json5pp::value ret_value = json5pp::array({});
        auto &ret = ret_value.as_array();
        for (int i = 0; i < RARRAY_LEN(v); i++) {
            ret.push_back(rb2json(rb_ary_entry(v, i)));
        }
        return ret_value;
    }
    
    if (RTEST(rb_funcall(v, rb_intern("is_a?"), 1, rb_cHash))) {
        json5pp::value ret_value = json5pp::object({});
        auto &ret = ret_value.as_object();
        
        
        VALUE keys = rb_funcall(v, rb_intern("keys"), 0);
        
        for (int i = 0; i < RARRAY_LEN(keys); i++) {
            VALUE key = rb_ary_entry(keys, i); SafeStringValue(key);
            VALUE val = rb_hash_aref(v, key);
            ret.emplace(RSTRING_PTR(key), rb2json(val));
        }
        
        return ret_value;
    }
    
    throw Exception(Exception::MKXPError, "Invalid value for JSON: %s", RSTRING_PTR(rb_inspect(v)));
    
    // This should be unreachable
    return json5pp::value(0);
}

RB_METHOD_GUARD(httpJsonParse) {
    RB_UNUSED_PARAM;
    
    VALUE jsonv;
    rb_scan_args(argc, argv, "1", &jsonv);
    SafeStringValue(jsonv);
    
    json5pp::value v;
    try {
        v = json5pp::parse5(RSTRING_PTR(jsonv));
    }
    catch (const std::exception &e) {
        throw Exception(Exception::MKXPError, "Failed to parse JSON: %s", e.what());
    }
    
    return json2rb(v);
}
RB_METHOD_GUARD_END

RB_METHOD_GUARD(httpJsonStringify) {
    RB_UNUSED_PARAM;
    
    VALUE obj;
    rb_scan_args(argc, argv, "1", &obj);
    
    json5pp::value v = rb2json(obj);
    return rb_utf8_str_new_cstr(v.stringify5(json5pp::rule::space_indent<>()).c_str());
}
RB_METHOD_GUARD_END

// --- FGplayNetwork: TCP connections for the game's own sockets --------------
// The Ruby side (http_compat.rb) wraps the descriptor in a TCPSocket (an IO).

namespace {

// Scalars and fixed buffers only: MRI may longjmp out of argument coercion.
struct TCPConnectContext {
    char host[256];
    int port;
    int timeout;
    int fd;
    bool failed;
    int kind;
    int code;
    char error[512];
};

static void *performTCPConnect(void *opaque) noexcept {
    TCPConnectContext *context = static_cast<TCPConnectContext *>(opaque);
    try {
        mkxp_net::NetworkError error;
        context->fd = mkxp_net::openTCPConnection(context->host, context->port,
                                                  context->timeout, error);
        if (context->fd < 0) {
            context->failed = true;
            context->kind = error.kind;
            context->code = error.code;
            snprintf(context->error, sizeof(context->error), "%s", error.message.c_str());
        }
    } catch (...) {
        context->failed = true;
        context->kind = mkxp_net::NetworkError::System;
        context->code = EIO;
        snprintf(context->error, sizeof(context->error), "TCP connection failed");
    }
    return nullptr;
}

} // namespace

RB_METHOD(fgplayTCPConnect) {
    RB_UNUSED_PARAM;
    VALUE host, port, timeout;
    rb_scan_args(argc, argv, "21", &host, &port, &timeout);
    SafeStringValue(host);
    TCPConnectContext context = {};
    const long length = RSTRING_LEN(host);
    if (length <= 0 || length >= static_cast<long>(sizeof(context.host)) ||
        memchr(RSTRING_PTR(host), '\0', length))
        rb_raise(rb_eArgError, "invalid host name");
    memcpy(context.host, RSTRING_PTR(host), length);
    context.port = NUM2INT(port);
    context.timeout = NIL_P(timeout) ? 15 : NUM2INT(timeout);
    context.fd = -1;
#if RAPI_MAJOR >= 2
    rb_thread_call_without_gvl(performTCPConnect, &context, nullptr, nullptr);
#else
    performTCPConnect(&context);
#endif
    if (!context.failed)
        return INT2NUM(context.fd);
    if (context.kind == mkxp_net::NetworkError::Resolve &&
        rb_const_defined(rb_cObject, rb_intern("SocketError")))
        rb_raise(rb_const_get(rb_cObject, rb_intern("SocketError")), "%s", context.error);
    errno = context.code ? context.code : EIO;
    rb_sys_fail(context.error);
    return Qnil;
}

// "certified_offline", "game_online" or "default": the policy latched by the
// host before any game script ran (guest ENV writes do not change it).
RB_METHOD(fgplayNetworkPolicy) {
    RB_UNUSED_PARAM;
    const char *policy = mkxp_net::certifiedOfflineNetworkPolicyActive()
        ? "certified_offline"
        : mkxp_net::gameOnlineNetworkPolicyActive() ? "game_online" : "default";
    return rb_str_new2(policy);
}

void httpBindingInit() {
    VALUE mNet = rb_define_module("HTTPLite");
    _rb_define_module_function(mNet, "get", httpGet);
    _rb_define_module_function(mNet, "post", httpPost);
    _rb_define_module_function(mNet, "post_body", httpPostBody);
    
    VALUE mNetJSON = rb_define_module_under(mNet, "JSON");
    _rb_define_module_function(mNetJSON, "stringify", httpJsonStringify);
    _rb_define_module_function(mNetJSON, "parse", httpJsonParse);

    VALUE mFGplayNetwork = rb_define_module("FGplayNetwork");
    _rb_define_module_function(mFGplayNetwork, "tcp_connect", fgplayTCPConnect);
    _rb_define_module_function(mFGplayNetwork, "policy", fgplayNetworkPolicy);
}
