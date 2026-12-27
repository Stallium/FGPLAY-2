# Prepared MRI18/19 adaptation (no execution yet)

`dialect-run.py` is a new versioned runner; the original failing `signal-policy.rb`, base runner and frozen cohort remain unchanged. `dialect-fixture.rb` is ASCII Ruby1.8-compatible: no keywords/new syntax, report_on_exception guarded, GC.compact guarded and logged explicitly. No equivalence claim for unsupported GC.compact;18/19 should log supported0,31 supported1.

Normal A/B contains26 checks perVM: fresh globals/constants, private input/filenos, private output/error, GC object preservation, worker return/raise rescued/kill/cancel blocking I/O, USR1 from primary and Ruby worker, IGNORE, default INT rescued, sig0, group/foreignPID/KILL/STOP/SEGV rejected, closed-pipe EPIPE and continue. No duplicate80-check STDIO suite; initializer/destroy, strict resources and host FILE/inode/bytes/offset/flags gates still apply. Return TERM scenario is4 fresh checks perVM then uncaughtTERM; requires protected-eval nonzero, real cleanup143, successful domain/broker finish and unload, without OS reraising.

Trap context expectation is source-backed per dialect rather than invented: MRI18 `signal.c:540` uses rb_thread_trap_eval; `eval.c:13257+` switches curr_thread to main_thread for traps initiated by green workers. MRI19/31 use their main-thread queue. The fixture therefore expects Thread.main handler context from both callers, while allowing bounded polling after worker completion. Ruby18 scheduler is cooperative in this pinned core; its workers are green threads, not separate native pthreads. MRI19 v27 contains the prior v24 native-worker joins. This preparation has not verified those runtime behaviors.

`replay-policy-run.py` requires the first failed cohort as `--source-cohort`. It reuses exactly its generated host, fixture, domain/observer control and MRI helper bytes (pins checked) with the same v27 core; only broker C/header change. Corrected inspector metadata is separate from the executed child. Core and fixture identity must match the original receipt. This is the authorized retry for31 after root accepts the permanent host-native-SIGPIPE policy.

No MRI or simulator execution until root's broker acceptance and separate18/19 authorization after31 policy+TERM PASS. Global dispositions, MAIN/peer masks, ENV/STDIO are never restored. Only MRI owner context after leave may be restored. Kernel baseline is AFTER permanent broker install; native SIGPIPE consumption is the host policy, while Process.kill PIPE remains private VM semantics.


MRI18 INT getter correction, based on preserved failure + exact diagnostic:
rescue catches Interrupt but signo=nil. esignal_init stores internal literal
`signo`; rb_attr generated getter reads `@signo`. Mac MRI1.8.7 independent
object/rescue oracle also returnsnil (sim MRI1.8.8 distinct). The18-only
expectation requires rescue Interrupt AND nil getter; normal Process.kill
return cannot satisfy it.19/31 retain signo==SIGINT. See v27-18-directed-first,
v27-18-INT-diagnostic and v27-18-signo-oracle; no core change.

MRI18 `Init_syserr` registra EOPNOTSUPP pero no ENOTSUP; en Darwin son números distintos. La política C devuelve errno ENOTSUP=45. Por autorización root, los seis rechazos18 exigen `SystemCallError` con `errno == 45`, nunca retorno normal. MRI19/31 conservan clase Errno::ENOTSUP y su errno. El NameError anterior sigue registrado como fallo de fixture, sin reinterpretar su cohorte como PASS. El resto de la fixture se inspeccionó frente a métodos1.8: GC.compact/report_on_exception siguen guards, Errno::EPIPE sí está registrado, métodos Signal/Thread/IO utilizados existen.
