//
//  net.h
//  mkxp-z
//
//  Created by ゾロアーク on 12/29/20.
//

#ifndef net_h
#define net_h

#include <unordered_map>
#include <string>

namespace mkxp_net {

typedef std::unordered_map<std::string, std::string> StringMap;

// Capture the host policy before any game-controlled Ruby executes. Keeping
// the decision outside ENV prevents a script from re-enabling native HTTP by
// mutating its process environment after startup.
void refreshNetworkPolicyFromEnvironment();
bool certifiedOfflineNetworkPolicyActive();
// The player may let this game use the internet; the first connection asks.
bool gameOnlineNetworkPolicyActive();

// Asked before the first connection of a game-online session; answers
// whether the player allows it. Blocks while the player decides. Without a
// provider every game-online connection is refused.
typedef bool (*ConsentProvider)(const char *destination);
void setConsentProvider(ConsentProvider provider);

// Lets long waits (the player's answer, a slow server) end when the host
// closes the game. Without a provider they only end by themselves.
typedef bool (*InterruptProvider)();
void setInterruptProvider(InterruptProvider provider);
bool interruptRequested();

// Marks the calling thread as waiting for a server, so the host can tell the
// player why the game stands still and let them stop waiting.
class ServerWait {
public:
    ServerWait();
    ~ServerWait();
    ServerWait(const ServerWait &) = delete;
    ServerWait &operator=(const ServerWait &) = delete;
};
bool waitingForServer();
// Ends the waits in progress. The ones that begin in the next few seconds end
// too: a game that tries several addresses in a row is one wait to the player.
void cancelServerWaits();

struct NetworkError {
    enum Kind { None, Refused, Resolve, System };
    Kind kind = None;
    int code = 0;        // errno for Refused/System, EAI_* for Resolve
    std::string message;
};

// Opens a TCP connection for the game's own sockets and returns the
// descriptor (blocking mode, SIGPIPE disabled; the caller owns it), or -1
// with +error+ filled when the policy or the player refuses it, or it fails.
// Never throws: the caller may live in another image.
int openTCPConnection(const char *host, int port, int timeoutSeconds,
                      NetworkError &error);

class HTTPResponse {
public:
    int status();
    std::string &body();
    StringMap &headers();
    ~HTTPResponse();
    
private:
    int _status;
    std::string _body;
    StringMap _headers;
    HTTPResponse();
    
    friend class HTTPRequest;
};

class HTTPRequest {
public:
    HTTPRequest(const char *dest, bool follow_redirects = true);
    ~HTTPRequest();
    
    StringMap &headers();
    
    std::string destination;
    
    HTTPResponse get();
    HTTPResponse post(StringMap &postData);
    HTTPResponse post(const std::string &body, const char *content_type);
private:
    StringMap _headers;
    bool follow_location;

    // One request, following redirects across http and https when asked.
    HTTPResponse exchange(const char *operation, const char *verb,
                          const StringMap *form, const std::string *body,
                          const char *contentType);
};
}

#endif /* net_h */
