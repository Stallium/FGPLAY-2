/* Included at the end of the pinned MRI signal.c, after its own handlers.
 * Process.kill is a VM operation here: only this session's PID is supported.
 * The existing parser, dialect queue, trap execution and interrupt machinery
 * are retained. No OS signal is sent and no handler belonging to an extension
 * is invoked from an ordinary Ruby stack. This is intentionally narrower than
 * desktop process control; unsupported operations raise Errno::ENOTSUP. */
#if !defined(RPGMR_PRIVATE_SIGNAL_DOMAIN) || !defined(RPGMR_SESSION_RUBY_DIALECT)
#error This policy requires the explicit private-session build profile.
#endif

static VALUE
rpgmr_session_self_kill(int argc, const VALUE *argv, int sig)
{
    int i;
    int pending = 0;
    if (sig < 0) {
        errno = ENOTSUP;
        rb_sys_fail("process-group signals are unavailable in an embedded session");
    }
    if (sig >= NSIG) {
        errno = EINVAL;
        rb_sys_fail("invalid session signal");
    }
    if (sig == SIGKILL || sig == SIGSTOP || sig == SIGSEGV || sig == SIGBUS ||
        sig == SIGILL || sig == SIGFPE || sig == SIGVTALRM) {
        errno = ENOTSUP;
        rb_sys_fail("native control signals are reserved by the session host");
    }
    for (i = 1; i < argc; ++i) {
#if RPGMR_SESSION_RUBY_DIALECT == 18
        Check_Type(argv[i], T_FIXNUM);
        int pid = FIX2INT(argv[i]);
#else
        rb_pid_t pid = NUM2PIDT(argv[i]);
#endif
        if (pid != getpid()) {
            errno = ENOTSUP;
            rb_sys_fail("only this session can receive a script signal");
        }
        if (sig == 0) continue;
        struct sigaction action;
        if (sigaction(sig, NULL, &action)) rb_sys_fail("session signal action");
        if (action.sa_handler == SIG_IGN) continue;
#if RPGMR_SESSION_RUBY_DIALECT == 18
        if (action.sa_handler == sigpipe) continue;
#elif RPGMR_SESSION_RUBY_DIALECT == 31
        if (action.sa_handler == sig_do_nothing) continue;
#endif
        /* These defaults have no terminating/suspending effect in our VM
         * policy. Stop/continue of the host process is never a side effect. */
        if (action.sa_handler == SIG_DFL &&
            (sig == SIGCHLD || sig == SIGWINCH || sig == SIGURG || sig == SIGCONT))
            continue;
        if (action.sa_handler != (void (*)(int))sighandler) {
            errno = ENOTSUP;
            rb_sys_fail("this native signal disposition has no VM delivery adapter");
        }
        /* MRI18 preserves immediate/default delivery and greenthread pending
         * semantics; 19/31 enqueue and wake their existing timer machinery. */
        sighandler(sig);
        pending = 1;
    }
    if (pending) {
#if RPGMR_SESSION_RUBY_DIALECT == 18
        CHECK_INTS;
#elif RPGMR_SESSION_RUBY_DIALECT == 19
        rb_threadptr_check_signal(GET_VM()->main_thread);
        rb_thread_polling();
#elif RPGMR_SESSION_RUBY_DIALECT == 31
        rb_threadptr_check_signal(GET_VM()->ractor.main_thread);
        rb_thread_execute_interrupts(rb_thread_current());
#else
#error Unsupported MRI signal dialect
#endif
    }
    return INT2FIX(i - 1);
}
