// The engine's network layer against a local server that answers and one that
// accepts and stays silent. Nothing leaves this computer.
#include <arpa/inet.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <unistd.h>

#include <chrono>
#include <cstdio>
#include <functional>
#include <string>
#include <thread>

#include "net.h"
#include "util/exception.h"

static int failures = 0;

static void check(bool condition, const std::string &what) {
    printf("%s %s\n", condition ? "ok  " : "FAIL", what.c_str());
    if (!condition) ++failures;
}

/// Listens on a free port; answers every request with +reply+, or never.
static int serve(const char *reply) {
    const int server = socket(AF_INET, SOCK_STREAM, 0);
    sockaddr_in address = {};
    address.sin_family = AF_INET;
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    bind(server, reinterpret_cast<sockaddr *>(&address), sizeof(address));
    listen(server, 8);
    socklen_t size = sizeof(address);
    getsockname(server, reinterpret_cast<sockaddr *>(&address), &size);
    std::thread([server, reply] {
        for (;;) {
            const int client = accept(server, nullptr, nullptr);
            if (client < 0 || !reply) continue;
            char request[4096];
            read(client, request, sizeof(request));
            const std::string body = strncmp(request, "POST", 4) == 0 ? "posted" : reply;
            const std::string text = "HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: " +
                std::to_string(body.size()) + "\r\n\r\n" + body;
            write(client, text.data(), text.size());
            close(client);
        }
    }).detach();
    return ntohs(address.sin_port);
}

static double seconds(const std::function<void()> &work) {
    const auto start = std::chrono::steady_clock::now();
    work();
    return std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
}

static std::string get(const std::string &url) {
    try {
        return mkxp_net::HTTPRequest(url.c_str()).get().body();
    } catch (const Exception &error) {
        return error.msg;
    }
}

static bool closing = false;

int main() {
    const std::string answering = "http://127.0.0.1:" + std::to_string(serve("hello"));
    const std::string silentPort = std::to_string(serve(nullptr));
    const std::string silent = "http://127.0.0.1:" + silentPort;

    check(get(answering + "/a") == "hello", "a server that answers is read");
    mkxp_net::StringMap fields = {{"name", "value"}};
    check(mkxp_net::HTTPRequest((answering + "/b").c_str()).post(fields).body() == "posted", "a form is sent");
    check(mkxp_net::HTTPRequest((answering + "/c").c_str()).post(std::string("{}"), "application/json").body()
              == "posted", "a body is sent");
    check(!mkxp_net::waitingForServer(), "no wait is left over");

    // Closing the game ends the wait in progress.
    mkxp_net::setInterruptProvider([] { return closing; });
    std::string answer;
    std::thread closer([] {
        std::this_thread::sleep_for(std::chrono::milliseconds(400));
        check(mkxp_net::waitingForServer(), "the host sees the wait");
        closing = true;
    });
    double took = seconds([&] { answer = get(silent); });
    closer.join();
    closing = false;
    check(took < 2 && answer.find("cancelled") != std::string::npos, "closing the game leaves an http wait: " + answer);

    // So does the player's "stop waiting", and it covers the next attempts.
    std::thread player([] {
        std::this_thread::sleep_for(std::chrono::milliseconds(400));
        mkxp_net::cancelServerWaits();
    });
    took = seconds([&] { answer = get(silent); });
    player.join();
    check(took < 2 && answer.find("cancelled") != std::string::npos, "the player leaves an http wait: " + answer);
    took = seconds([&] { answer = get(silent); });
    check(took < 1 && answer.find("cancelled") != std::string::npos, "the next address is not waited for either");
    took = seconds([&] { answer = get("https://127.0.0.1:" + silentPort); });
    check(took < 1 && answer.find("cancelled") != std::string::npos, "nor an https one: " + answer);
    check(!mkxp_net::waitingForServer(), "no wait is left over");

    printf(failures ? "FAILED: %d\n" : "PASS network wait\n", failures);
    return failures ? 1 : 0;
}
