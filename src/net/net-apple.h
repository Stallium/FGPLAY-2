//
//  net-apple.h
//  FGplay
//
//  HTTPS for HTTPLite through the system's URL loading system. The engine
//  ships no TLS library, so https requests use the platform's TLS stack
//  (certificate validation included).
//

#ifndef net_apple_h
#define net_apple_h

#include <string>

#include "net.h"

namespace mkxp_net_apple {

struct Response {
    int status = 0;
    std::string body;
    mkxp_net::StringMap headers;
};

// Performs one request and waits for it (call it without the Ruby lock).
// Returns false with +error+ set when no HTTP response arrived: DNS, TLS,
// connection or timeout failures, or the host closing the game meanwhile.
bool perform(const std::string &method, const std::string &url,
             const mkxp_net::StringMap &headers, const std::string *body,
             const std::string &contentType, bool followRedirects,
             Response &response, std::string &error);

}

#endif /* net_apple_h */
