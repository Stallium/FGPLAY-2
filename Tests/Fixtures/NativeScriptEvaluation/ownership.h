#include <cstdio>
#include <cstdlib>
#include <stdexcept>
#include <string>

namespace fixture {
static unsigned liveOwners, constructedOwners, destroyedOwners;
[[noreturn]] static void fail(const char *message) {
    std::fprintf(stderr,"FAIL %s\n",message); std::_Exit(1);
}
static void check(bool value,const char *message) { if (!value) fail(message); }
// This actual std::string owner belongs to the caller, outside all rb_protect callbacks.
struct Owner {
    std::string bytes;
    explicit Owner(const std::string &source):bytes(source) { ++liveOwners; ++constructedOwners; }
    ~Owner() { --liveOwners; ++destroyedOwners; }
    Owner(const Owner &)=delete;
    Owner &operator=(const Owner &)=delete;
};
struct RubyEvaluationFailed:std::runtime_error {
    explicit RubyEvaluationFailed(int state):std::runtime_error("protected Ruby evaluation returned state "+std::to_string(state)) {}
};
}
