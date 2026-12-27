#include "prelude.h"
#include "font.inc"

int main(int argc,char **argv) {
    check(argc==2,"case argument");
    const int versions[]={1,2,3,1};
    SharedFontState state;
    for (int version:versions) {
        rgssVer=version;
        Font::initDefaults(state);
        check(FontPrivate::defaultColor==&FontPrivate::defaultColorTmp &&
              FontPrivate::defaultOutColor==&FontPrivate::defaultOutColorTmp,
              "reset must publish temporary colors before next constructor");
        Font font;
        check(same(*font.p->color,255,255,255,255),"fresh foreground values");
        check(same(*font.p->outColor,0,0,0,128),"fresh outline values");
        Color *borrowed=new Color(1,2,3,4),*outline=new Color(5,6,7,8);
        Font::initDefaultDynAttribs(borrowed,outline);
        borrowed->r=42; outline->a=99;
        if (std::strcmp(argv[1],"negative")==0) {
            // Safe old reset control: keep native colors alive; never dereference stale memory.
            Font::initDefaults(state);
            check(FontPrivate::defaultColor==&FontPrivate::defaultColorTmp,
                  "reset must publish temporary colors before next constructor");
        }
        delete borrowed; delete outline;
        // Current code must handle genuinely dangling borrowed pointers without reading them.
        Font::initDefaults(state);
        Font next;
        check(same(*next.p->color,255,255,255,255),"first-session mutation persisted");
        check(same(*next.p->outColor,0,0,0,128),"first-session outline mutation persisted");
        // Temporary values themselves may have been changed by RGSS1/2 fallback colors.
        FontPrivate::defaultColorTmp.r=90; FontPrivate::defaultOutColorTmp.a=91;
    }
    check(heapColors.empty(),"native colors leak");
    std::puts("PASS reset RGSS1,2,3,3-to-1; dangling borrowed values not read");
}
