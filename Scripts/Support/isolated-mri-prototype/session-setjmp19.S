// Prototype embedding thunks: Mach-O adds an underscore to C names.
// C _setjmp/_longjmp preserve registers without restoring a process signal mask.
// C setjmp/longjmp are different APIs and must not be selected here.
#if defined(__aarch64__) || defined(__arm64__)
.text
.p2align 2
.globl _mkxp_ruby19_setjmp
_mkxp_ruby19_setjmp:
    b __setjmp
.globl _mkxp_ruby19_longjmp
_mkxp_ruby19_longjmp:
    b __longjmp
#endif
