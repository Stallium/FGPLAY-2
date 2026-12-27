// GL is replaced with bookkeeping; TexPool's shipped implementation is used.
#include <cstdint>
#include <cstddef>
#include <vector>
#include <map>
#include <list>
#include <utility>
#include <algorithm>
#include <cassert>
#include <cstring>
#include <stdexcept>
#include <iostream>
namespace TEX { typedef unsigned ID; }
namespace FBO { typedef unsigned ID; }
struct TEXFBO {
    unsigned tex = 0, fbo = 0, generation = 1;
    int width = 0, height = 0;
    static unsigned currentGeneration, nextID;
    static std::map<unsigned, unsigned> deletes;
    bool operator==(const TEXFBO &o) const { return tex == o.tex && fbo == o.fbo; }
    static void init(TEXFBO &o) { o.tex = o.fbo = ++nextID; o.generation = currentGeneration; }
    static void allocEmpty(TEXFBO &o, int w, int h) { o.width = w; o.height = h; }
    static void linkFBO(TEXFBO &) {}
    static void fini(TEXFBO &o) { if (o.tex) { assert(++deletes[o.tex] == 1); } }
    static void clear(TEXFBO &o) { o.tex = o.fbo = 0; o.width = o.height = 0; }
};
unsigned TEXFBO::currentGeneration = 1, TEXFBO::nextID = 0;
std::map<unsigned, unsigned> TEXFBO::deletes;
template<class K, class V> using BoostHash = std::map<K, V>;
struct GLState { struct { int maxTexSize = 16384; } caps; } glState;
struct Exception : std::runtime_error {
    enum { MKXPError };
    template<class... A> Exception(int, const char *msg, A...) : std::runtime_error(msg) {}
};
struct TexPoolPrivate;
class TexPool {
public:
    TexPool(uint32_t maxMemSize = 20000000);
    ~TexPool();
    TEXFBO request(int width, int height);
    void release(TEXFBO &obj);
    void disable();
    void clear();
    TexPoolPrivate *p; // Inspect accounting, without changing the implementation.
};
