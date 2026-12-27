#include "runtime-session-options.h"
//
//  net.cpp
//  mkxp-z
//
//  Created by ゾロアーク on 12/29/20.
//

#include <stdio.h>
#include <memory>
#include <atomic>
#include <chrono>
#include <cctype>
#include <cerrno>
#include <cstdlib>
#include <cstring>
#include <future>
#include <thread>

#include <fcntl.h>
#include <netdb.h>
#include <poll.h>
#include <sys/socket.h>
#include <unistd.h>

#if defined(MKXPZ_SSL)
#define CPPHTTPLIB_OPENSSL_SUPPORT
#endif
#include "httplib.h"

#include "util/exception.h"

#include "LUrlParser.h"
#include "net.h"
#include "net-apple.h"

const char* httpErrorNames[] = {
    "Success",
    "Unknown",
    "Connection",
    "Bind IP Address",
    "Read",
    "Write",
    "Exceed Redirect Count",
    "Canceled",
    "SSLConnection",
    "SSL Loading Certs",
    "SSL Server Verification",
    "Unsupported Multipart Boundary Chars"
};

const char *urlErrorNames[] = {
    "OK",
    "Uninitialized",
    "No URL Character",
    "Invalid Scheme Name",
    "No Double Slash",
    "No At Sign",
    "Unexpected End-Of-Line",
    "No Slash"
};

LUrlParser::ParseURL readURL(const char *url) {
    LUrlParser::ParseURL p = LUrlParser::ParseURL::parseURL(std::string(url));
    if (!p.isValid() || p.errorCode_){
        throw Exception(Exception::MKXPError, "Invalid URL: %s", urlErrorNames[p.errorCode_]);
    }
    return p;
}

std::string getHost(LUrlParser::ParseURL url) {
    std::string host;
    host += url.scheme_;
    host += "://";
    host += url.host_;

    int port;
    if (!url.port_.empty() && url.getPort(&port)) {
        host += ":";
        host += std::to_string(port);
    }
    return host;
}

std::string getPath(LUrlParser::ParseURL url) {
    std::string path = "/";
    path += url.path_;

    if (!url.query_.empty()) {
        path += "?";
        path += url.query_;
    }

    return path;
}


using namespace mkxp_net;

namespace {

std::atomic<bool> sCertifiedOfflineNetworkPolicy(false);
std::atomic<bool> sGameOnlineNetworkPolicy(false);
std::atomic<ConsentProvider> sConsentProvider(nullptr);
std::atomic<InterruptProvider> sInterruptProvider(nullptr);
std::atomic<int> sServerWaits(0);
std::atomic<int64_t> sWaitsCancelledUntil(0);

int64_t steadyMilliseconds() {
    return std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count();
}

const int kMaximumRedirects = 10;

void enforceNetworkAccessAllowed(const char *operation) {
    if (mkxp_net::certifiedOfflineNetworkPolicyActive()) {
        throw Exception(
            Exception::MKXPError,
            "Network disabled by certified offline host policy (%s)",
            operation);
    }
}

// Game-online sessions reach the network only after the player allows it.
// The provider asks once per session and remembers the answer.
bool playerAllowsConnection(const std::string &destination) {
    if (!mkxp_net::gameOnlineNetworkPolicyActive())
        return true;
    ConsentProvider provider = sConsentProvider.load(std::memory_order_acquire);
    return provider && provider(destination.c_str());
}

void enforcePlayerConsent(const char *operation, const std::string &destination) {
    if (!playerAllowsConnection(destination)) {
        throw Exception(
            Exception::MKXPError,
            "Network access not allowed by the player (%s %s)",
            operation, destination.c_str());
    }
}

// "host" or "host:port" when the URL names a port.
std::string destinationOf(const LUrlParser::ParseURL &url) {
    std::string destination = url.host_;
    if (!url.port_.empty())
        destination += ":" + url.port_;
    return destination;
}

std::string lowercase(std::string text) {
    for (auto &c : text)
        c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
    return text;
}

// The redirect target of +base+ for a Location header (absolute, scheme
// relative, host relative or path relative).
std::string resolveLocation(const std::string &base, const std::string &location) {
    const std::string lowered = lowercase(location);
    if (lowered.compare(0, 7, "http://") == 0 || lowered.compare(0, 8, "https://") == 0)
        return location;
    LUrlParser::ParseURL url = readURL(base.c_str());
    if (location.compare(0, 2, "//") == 0)
        return url.scheme_ + ":" + location;
    const std::string origin = getHost(url);
    if (!location.empty() && location[0] == '/')
        return origin + location;
    std::string directory = "/" + url.path_;
    directory.erase(directory.rfind('/') + 1);
    return origin + directory + location;
}

bool isRedirect(int status) {
    return status == 301 || status == 302 || status == 303 ||
           status == 307 || status == 308;
}

// application/x-www-form-urlencoded, encoded like the plain-HTTP client.
std::string encodeForm(const StringMap &form) {
    static const char hex[] = "0123456789ABCDEF";
    std::string encoded;
    for (auto const &field : form) {
        if (!encoded.empty())
            encoded += '&';
        for (int part = 0; part < 2; ++part) {
            const std::string &text = part == 0 ? field.first : field.second;
            for (unsigned char c : text) {
                if (std::isalnum(c) || std::strchr("-_.!~*'()", c)) {
                    encoded += static_cast<char>(c);
                } else {
                    encoded += '%';
                    encoded += hex[c >> 4];
                    encoded += hex[c & 15];
                }
            }
            if (part == 0)
                encoded += '=';
        }
    }
    return encoded;
}

} // anonymous namespace

void mkxp_net::refreshNetworkPolicyFromEnvironment() {
#if TARGET_OS_IPHONE
    // The historical API name remains for the monolithic binding ABI. iOS
    // host policy is configured explicitly, independently of guest ENV writes.
    const RPGMRRuntimeSessionOptions options = mkxp_copyRuntimeSessionOptions();
    sCertifiedOfflineNetworkPolicy.store(options.certifiedOffline,
                                         std::memory_order_release);
    sGameOnlineNetworkPolicy.store(options.gameOnline && !options.certifiedOffline,
                                   std::memory_order_release);
#else
    const char *policy = std::getenv("RPGMR_NETWORK_POLICY");
    sCertifiedOfflineNetworkPolicy.store(
        policy && std::strcmp(policy, "certified_offline") == 0,
        std::memory_order_release);
    sGameOnlineNetworkPolicy.store(
        policy && std::strcmp(policy, "game_online") == 0,
        std::memory_order_release);
#endif
}

bool mkxp_net::certifiedOfflineNetworkPolicyActive() {
    return sCertifiedOfflineNetworkPolicy.load(std::memory_order_acquire);
}

bool mkxp_net::gameOnlineNetworkPolicyActive() {
    return sGameOnlineNetworkPolicy.load(std::memory_order_acquire);
}

void mkxp_net::setConsentProvider(ConsentProvider provider) {
    sConsentProvider.store(provider, std::memory_order_release);
}

void mkxp_net::setInterruptProvider(InterruptProvider provider) {
    sInterruptProvider.store(provider, std::memory_order_release);
}

bool mkxp_net::interruptRequested() {
    InterruptProvider provider = sInterruptProvider.load(std::memory_order_acquire);
    return (provider && provider()) ||
           steadyMilliseconds() < sWaitsCancelledUntil.load(std::memory_order_acquire);
}

mkxp_net::ServerWait::ServerWait() {
    sServerWaits.fetch_add(1, std::memory_order_acq_rel);
}

mkxp_net::ServerWait::~ServerWait() {
    sServerWaits.fetch_sub(1, std::memory_order_acq_rel);
}

bool mkxp_net::waitingForServer() {
    return sServerWaits.load(std::memory_order_acquire) > 0;
}

void mkxp_net::cancelServerWaits() {
    sWaitsCancelledUntil.store(steadyMilliseconds() + 10000, std::memory_order_release);
}

HTTPResponse::HTTPResponse() :
    _headers(StringMap()),
    _status(0),
    _body(std::string())
{}

HTTPResponse::~HTTPResponse() {}

std::string &HTTPResponse::body() {
    return _body;
}

StringMap &HTTPResponse::headers() {
    return _headers;
}

int HTTPResponse::status() {
    return _status;
}

HTTPRequest::HTTPRequest(const char *dest, bool follow_redirects) :
    destination(std::string(dest)),
    _headers(StringMap()),
    follow_location(follow_redirects)
{
    enforceNetworkAccessAllowed("HTTPLite request construction");
}

HTTPRequest::~HTTPRequest() {}

StringMap &HTTPRequest::headers() {
    return _headers;
}

HTTPResponse HTTPRequest::get() {
    enforceNetworkAccessAllowed("HTTPLite GET");
    auto target = readURL(destination.c_str());
    enforcePlayerConsent("GET", destinationOf(target));
    return exchange("GET", "GET", nullptr, nullptr, nullptr);
}

HTTPResponse HTTPRequest::post(StringMap &postData) {
    enforceNetworkAccessAllowed("HTTPLite POST");
    auto target = readURL(destination.c_str());
    enforcePlayerConsent("POST", destinationOf(target));
    return exchange("POST", "POST", &postData, nullptr, nullptr);
}

HTTPResponse HTTPRequest::post(const std::string &body, const char *content_type) {
    enforceNetworkAccessAllowed("HTTPLite POST body");
    auto target = readURL(destination.c_str());
    enforcePlayerConsent("POST", destinationOf(target));
    return exchange("POST", "POST", nullptr, &body,
                    content_type ? content_type : "");
}

// https goes through the system's URL loading (system TLS; the engine has no
// TLS library). http keeps the plain client, which follows redirects here so
// that an http URL that moved to https still works.
HTTPResponse HTTPRequest::exchange(const char *operation, const char *verb,
                                   const StringMap *form, const std::string *body,
                                   const char *contentType) {
    std::string url = destination;
    std::string method = verb;
    std::string payload;
    std::string payloadType;
    if (form) {
        payload = encodeForm(*form);
        payloadType = "application/x-www-form-urlencoded";
    } else if (body) {
        payload = *body;
        payloadType = contentType ? contentType : "";
    }
    bool hasPayload = form || body;
    const ServerWait waiting;

    for (int hop = 0; hop <= kMaximumRedirects; ++hop) {
        auto target = readURL(url.c_str());
        const std::string scheme = lowercase(target.scheme_);
        HTTPResponse ret;

        if (scheme == "https") {
            mkxp_net_apple::Response response;
            std::string error;
            if (!mkxp_net_apple::perform(method, url, _headers,
                                         hasPayload ? &payload : nullptr,
                                         payloadType, follow_location,
                                         response, error)) {
                throw Exception(Exception::MKXPError, "Failed to %s %s (%s)",
                                operation, destination.c_str(), error.c_str());
            }
            ret._status = response.status;
            ret._body = std::move(response.body);
            ret._headers = std::move(response.headers);
            return ret;
        }
        if (scheme != "http") {
            throw Exception(Exception::MKXPError, "Failed to %s %s (unsupported scheme '%s')",
                            operation, destination.c_str(), target.scheme_.c_str());
        }

        if (interruptRequested()) {
            throw Exception(Exception::MKXPError, "Failed to %s %s (cancelled)",
                            operation, destination.c_str());
        }
        std::shared_ptr<httplib::Client> client;
        try {
            client = std::make_shared<httplib::Client>(getHost(target).c_str());
        }
        catch (std::exception &e) {
            throw Exception(Exception::MKXPError, "Failed to create HTTP client (%s)", e.what());
        }
        client->set_follow_location(false);
        client->set_connection_timeout(15);
        client->set_read_timeout(30);

        httplib::Headers head;
        for (auto const &h : _headers)
            head.emplace(h.first, h.second);

        const bool postsForm = form && hop == 0;
        httplib::Params fields;
        if (postsForm)
            fields.insert(form->begin(), form->end());
        // On a thread of its own, which keeps all it uses: a server that never
        // answers must not hold a game that is closing, nor a player who no
        // longer wants to wait.
        std::packaged_task<httplib::Result()> request(
            [client, method, path = getPath(target), head, postsForm, fields, payload, payloadType] {
                if (method != "POST")
                    return client->Get(path.c_str(), head);
                return postsForm ? client->Post(path.c_str(), head, fields)
                                 : client->Post(path.c_str(), head, payload, payloadType.c_str());
            });
        std::future<httplib::Result> answer = request.get_future();
        std::thread(std::move(request)).detach();
        while (answer.wait_for(std::chrono::milliseconds(100)) != std::future_status::ready) {
            if (interruptRequested()) {
                client->stop();
                throw Exception(Exception::MKXPError, "Failed to %s %s (cancelled)",
                                operation, destination.c_str());
            }
        }
        httplib::Result result = answer.get();
        if (!result) {
            auto err = result.error();
            std::string errname = httplib::to_string(err);
            throw Exception(Exception::MKXPError, "Failed to %s %s (%i: %s)",
                            operation, destination.c_str(), err, errname.c_str());
        }

        auto response = result.value();
        auto location = response.headers.find("Location");
        if (follow_location && isRedirect(response.status) &&
            location != response.headers.end() && !location->second.empty()) {
            url = resolveLocation(url, location->second);
            // Browsers turn a redirected POST into a GET except for 307/308.
            if (response.status != 307 && response.status != 308 && method == "POST") {
                method = "GET";
                hasPayload = false;
                payload.clear();
                payloadType.clear();
            }
            continue;
        }

        ret._status = response.status;
        ret._body = response.body;
        for (auto const &h : response.headers)
            ret._headers.emplace(h.first, h.second);
        return ret;
    }
    throw Exception(Exception::MKXPError, "Failed to %s %s (%s)",
                    operation, destination.c_str(), httpErrorNames[6]);
}

// --- TCP --------------------------------------------------------------------

namespace {

int connectTCP(const char *host, int port, int timeoutSeconds) {
    const std::string hostName = host ? host : "";
    const std::string destination = hostName + ":" + std::to_string(port);
    if (certifiedOfflineNetworkPolicyActive()) {
        throw NetworkError{NetworkError::Refused, EACCES,
            "Network disabled by certified offline host policy (TCP connect)"};
    }
    if (hostName.empty() || port <= 0 || port > 65535) {
        throw NetworkError{NetworkError::Resolve, EAI_NONAME,
            "Invalid TCP destination " + destination};
    }
    if (!playerAllowsConnection(destination)) {
        throw NetworkError{NetworkError::Refused, EACCES,
            "Network access not allowed by the player (TCP " + destination + ")"};
    }

    const ServerWait waiting;
    addrinfo hints = {};
    hints.ai_family = AF_UNSPEC;
    hints.ai_socktype = SOCK_STREAM;
    hints.ai_protocol = IPPROTO_TCP;
#ifdef AI_DEFAULT
    // Lets an IPv4 literal reach its server from an IPv6-only (NAT64) network.
    hints.ai_flags = AI_DEFAULT;
#endif
    addrinfo *addresses = nullptr;
    const std::string service = std::to_string(port);
    const int resolved = getaddrinfo(hostName.c_str(), service.c_str(), &hints, &addresses);
    if (resolved != 0 || !addresses) {
        throw NetworkError{NetworkError::Resolve, resolved,
            std::string("getaddrinfo: ") + gai_strerror(resolved)};
    }

    const auto deadline = std::chrono::steady_clock::now() +
        std::chrono::seconds(timeoutSeconds > 0 ? timeoutSeconds : 15);
    int lastError = ECONNREFUSED;
    int connected = -1;
    for (addrinfo *address = addresses; address && connected < 0; address = address->ai_next) {
        int fd = socket(address->ai_family, address->ai_socktype, address->ai_protocol);
        if (fd < 0) {
            lastError = errno;
            continue;
        }
        int on = 1;
#ifdef SO_NOSIGPIPE
        // A write to a peer that hung up must fail with EPIPE, not kill the app.
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof(on));
#endif
        (void)on;
        const int flags = fcntl(fd, F_GETFL, 0);
        fcntl(fd, F_SETFL, flags | O_NONBLOCK);
        int status = connect(fd, address->ai_addr, address->ai_addrlen);
        if (status != 0 && errno == EINPROGRESS) {
            status = -1;
            lastError = ETIMEDOUT;
            while (std::chrono::steady_clock::now() < deadline) {
                if (interruptRequested()) {
                    lastError = ECANCELED;
                    break;
                }
                pollfd watched = {fd, POLLOUT, 0};
                const int ready = poll(&watched, 1, 100);
                if (ready < 0 && errno != EINTR) {
                    lastError = errno;
                    break;
                }
                if (ready > 0) {
                    int socketError = 0;
                    socklen_t length = sizeof(socketError);
                    getsockopt(fd, SOL_SOCKET, SO_ERROR, &socketError, &length);
                    if (socketError == 0)
                        status = 0;
                    else
                        lastError = socketError;
                    break;
                }
            }
        } else if (status != 0) {
            lastError = errno;
        }
        if (status == 0) {
            fcntl(fd, F_SETFL, flags & ~O_NONBLOCK);
            connected = fd;
        } else {
            close(fd);
            if (lastError == ECANCELED || std::chrono::steady_clock::now() >= deadline)
                break;
        }
    }
    freeaddrinfo(addresses);
    if (connected < 0) {
        throw NetworkError{NetworkError::System, lastError,
            "connect(2) to " + destination + ": " + std::strerror(lastError)};
    }
    return connected;
}

} // anonymous namespace

int mkxp_net::openTCPConnection(const char *host, int port, int timeoutSeconds,
                                NetworkError &error) {
    error = NetworkError();
    try {
        return connectTCP(host, port, timeoutSeconds);
    } catch (const NetworkError &failure) {
        error = failure;
    } catch (const std::exception &failure) {
        error = NetworkError{NetworkError::System, EIO, failure.what()};
    } catch (...) {
        error = NetworkError{NetworkError::System, EIO, "TCP connection failed"};
    }
    return -1;
}
