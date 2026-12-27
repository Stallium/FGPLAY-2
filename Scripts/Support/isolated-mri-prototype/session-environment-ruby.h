/* Included only in MRI hash.c, after Ruby headers. Keep each read alive across
 * allocations, GC/finalizers, yields and nested ENV operations. Volatile VALUE
 * in the caller is a conservative GC root in all three supported dialects.
 * Copy native bytes BEFORE allocating the Ruby owner: the caller's name may
 * itself point into a Ruby String that a finalizer can mutate. Protect owner
 * allocation so an exception also releases the as-yet-unowned native read.
 * No Ruby API runs under the ENV mutex.
 * Normal returns release native storage through the caller's cleanup guard.
 * Ruby longjmps bypass C cleanup; the GC owner still releases that storage. */
#include "session-environment.h"

static VALUE
rpgmr_ruby_environment_owner(VALUE unused)
{
    (void)unused;
    // Common function ABI avoids MRI31's old configure-time Clang macro probe.
    return rb_data_object_alloc(rb_cObject, 0, 0,
                                rpgmr_session_environment_read_release);
}

static char **
rpgmr_ruby_environment_read(volatile VALUE *owner, const char *name)
{
    RPGMREnvironmentRead *read = rpgmr_session_environment_read(
        NIL_P(*owner) ? 0 : DATA_PTR(*owner), name);
    if (!read) rb_memerror();
    if (NIL_P(*owner)) {
        int state = 0;
        *owner = rb_protect(rpgmr_ruby_environment_owner, Qnil, &state);
        if (state) {
            rpgmr_session_environment_read_release(read);
            rb_jump_tag(state);
        }
    }
    DATA_PTR(*owner) = read;
    return rpgmr_session_environment_read_entries(read);
}

static void
rpgmr_ruby_environment_release(volatile VALUE *owner)
{
    if (!NIL_P(*owner)) {
        rpgmr_session_environment_read_release(DATA_PTR(*owner));
        DATA_PTR(*owner) = 0;
    }
}
