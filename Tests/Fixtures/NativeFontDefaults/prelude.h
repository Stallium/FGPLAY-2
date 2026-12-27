#include <cassert>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <new>
#include <string>
#include <vector>
#include <set>

// Explicit graphics dependency stub: only value-copy and native ownership.
static std::set<void *> heapColors;
static unsigned allocCalls, allocFailAt, freedColors;
struct Color {
    double r,g,b,a;
    Color(double r=0,double g=0,double b=0,double a=0):r(r),g(g),b(b),a(a){}
    static void *operator new(std::size_t size) {
        if (++allocCalls == allocFailAt) throw std::bad_alloc();
        void *p = ::operator new(size); heapColors.insert(p); return p;
    }
    static void operator delete(void *p) noexcept {
        if (p) { if (heapColors.erase(p)!=1) std::abort(); ++freedColors; }
        ::operator delete(p);
    }
};
struct TTF_Font {};
struct SharedFontState {};
static int rgssVer=1;
struct FontPrivate;
class Font {
public:
    FontPrivate *p;
    Font(const std::vector<std::string> *names=nullptr,int size=0);
    ~Font();
    void setName(const std::vector<std::string> &);
    static void setDefaultName(const std::vector<std::string> &,const SharedFontState &);
    static void initDefaults(const SharedFontState &);
    static void initDefaultDynAttribs(Color *,Color *);
};
static bool same(const Color &c,double r,double g,double b,double a) {
    return c.r==r && c.g==g && c.b==b && c.a==a;
}
static void check(bool okay,const char *message) {
    if (!okay) { std::fprintf(stderr,"FAIL %s\n",message); std::exit(1); }
}
