//
//  net-apple.mm
//  FGplay
//
//  See net-apple.h. Works with and without ARC.
//

#include "net-apple.h"

#import <Foundation/Foundation.h>

#include <atomic>
#include <memory>

#if __has_feature(objc_arc)
#define FGPLAY_NET_RETAIN(object) (object)
#else
#define FGPLAY_NET_RETAIN(object) [(object) retain]
#endif

// Answers every redirect with "do not follow": the 3xx response itself is
// handed to the game, as the plain HTTP client does without follow_location.
@interface FGplayNetworkRedirectBlocker : NSObject <NSURLSessionTaskDelegate>
@end

@implementation FGplayNetworkRedirectBlocker
- (void)URLSession:(NSURLSession *)session
              task:(NSURLSessionTask *)task
willPerformHTTPRedirection:(NSHTTPURLResponse *)response
        newRequest:(NSURLRequest *)request
 completionHandler:(void (^)(NSURLRequest *))completionHandler {
    completionHandler(nil);
}
@end

namespace {

// Ephemeral: no cookies, cache or credentials are kept between requests or
// written to disk, like the plain HTTP client.
NSURLSession *makeSession(bool followRedirects) {
    NSURLSessionConfiguration *configuration =
        [NSURLSessionConfiguration ephemeralSessionConfiguration];
    configuration.timeoutIntervalForRequest = 30;
    configuration.timeoutIntervalForResource = 180;
    configuration.waitsForConnectivity = NO;
    configuration.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    configuration.HTTPCookieAcceptPolicy = NSHTTPCookieAcceptPolicyNever;
    configuration.HTTPShouldSetCookies = NO;
    configuration.URLCache = nil;
    id<NSURLSessionDelegate> delegate = nil;
    if (!followRedirects)
        delegate = [[FGplayNetworkRedirectBlocker alloc] init];
    NSURLSession *session = [NSURLSession sessionWithConfiguration:configuration
                                                          delegate:delegate
                                                     delegateQueue:nil];
#if !__has_feature(objc_arc)
    [(id)delegate release];
#endif
    return FGPLAY_NET_RETAIN(session);
}

NSURLSession *sharedSession(bool followRedirects) {
    static NSURLSession *following = makeSession(true);
    static NSURLSession *blocking = makeSession(false);
    return followRedirects ? following : blocking;
}

// Headers the URL loading system owns; a game's own values would be ignored
// or make the request invalid.
bool isReservedHeader(NSString *name) {
    static NSSet<NSString *> *reserved = FGPLAY_NET_RETAIN(([NSSet setWithArray:@[
        @"host", @"content-length", @"connection", @"proxy-connection",
        @"keep-alive", @"transfer-encoding", @"upgrade"
    ]]));
    return [reserved containsObject:name.lowercaseString];
}

NSString *string(const std::string &text) {
    NSString *converted = [[NSString alloc] initWithBytes:text.data()
                                                   length:text.size()
                                                 encoding:NSUTF8StringEncoding];
    if (!converted) {
        // Not UTF-8 (a Windows code page): keep every byte.
        converted = [[NSString alloc] initWithBytes:text.data()
                                             length:text.size()
                                           encoding:NSISOLatin1StringEncoding];
    }
#if !__has_feature(objc_arc)
    [converted autorelease];
#endif
    return converted ?: @"";
}

std::string utf8(NSString *text) {
    const char *bytes = text.UTF8String;
    return bytes ? std::string(bytes) : std::string();
}

// The game may pass spaces or other characters a URL may not contain.
NSURL *requestURL(const std::string &text) {
    NSString *value = string(text);
    NSURL *url = [NSURL URLWithString:value];
    if (url)
        return url;
    NSMutableCharacterSet *allowed = [[NSCharacterSet URLQueryAllowedCharacterSet] mutableCopy];
    [allowed addCharactersInString:@"#%"];
    NSString *escaped = [value stringByAddingPercentEncodingWithAllowedCharacters:allowed];
#if !__has_feature(objc_arc)
    [allowed release];
#endif
    return escaped ? [NSURL URLWithString:escaped] : nil;
}

// Shared by the completion handler and the waiting thread, which may give up
// first (the game is closing); whichever finishes last frees it.
struct Exchange {
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    bool received = false;
    int status = 0;
    std::string body;
    mkxp_net::StringMap headers;
    std::string error;
    ~Exchange() {
#if !__has_feature(objc_arc)
        dispatch_release(done);
#endif
    }
};

} // namespace

bool mkxp_net_apple::perform(const std::string &method, const std::string &url,
                             const mkxp_net::StringMap &headers, const std::string *body,
                             const std::string &contentType, bool followRedirects,
                             Response &response, std::string &error) {
    @autoreleasepool {
        NSURL *target = requestURL(url);
        if (!target || !target.host) {
            error = "invalid URL";
            return false;
        }
        NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:target];
        request.HTTPMethod = string(method);
        request.HTTPShouldHandleCookies = NO;
        for (auto const &header : headers) {
            NSString *name = string(header.first);
            if (name.length == 0 || isReservedHeader(name))
                continue;
            [request setValue:string(header.second) forHTTPHeaderField:name];
        }
        if (body) {
            request.HTTPBody = [NSData dataWithBytes:body->data() length:body->size()];
            if (!contentType.empty())
                [request setValue:string(contentType) forHTTPHeaderField:@"Content-Type"];
        }

        auto exchange = std::make_shared<Exchange>();
        NSURLSessionDataTask *task = [sharedSession(followRedirects)
            dataTaskWithRequest:request
              completionHandler:^(NSData *data, NSURLResponse *reply, NSError *failure) {
                  NSHTTPURLResponse *http = [reply isKindOfClass:[NSHTTPURLResponse class]]
                      ? (NSHTTPURLResponse *)reply : nil;
                  if (http) {
                      exchange->received = true;
                      exchange->status = static_cast<int>(http.statusCode);
                      if (data.length)
                          exchange->body.assign(static_cast<const char *>(data.bytes), data.length);
                      [http.allHeaderFields enumerateKeysAndObjectsUsingBlock:^(id key, id value, BOOL *stop) {
                          (void)stop;
                          exchange->headers.emplace(utf8([key description]), utf8([value description]));
                      }];
                  } else {
                      exchange->error = failure
                          ? utf8(failure.localizedDescription) + " (" + utf8(failure.domain) + " " +
                                std::to_string(static_cast<long>(failure.code)) + ")"
                          : std::string("no HTTP response");
                  }
                  dispatch_semaphore_signal(exchange->done);
              }];
        [task resume];

        // Waits in short slices: closing the game, or the player's "stop
        // waiting", cancels the request.
        while (dispatch_semaphore_wait(exchange->done,
                                       dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC)) != 0) {
            if (mkxp_net::interruptRequested()) {
                [task cancel];
                error = "cancelled";
                return false;
            }
        }
        if (!exchange->received) {
            error = exchange->error;
            return false;
        }
        response.status = exchange->status;
        response.body = std::move(exchange->body);
        response.headers = std::move(exchange->headers);
        return true;
    }
}
