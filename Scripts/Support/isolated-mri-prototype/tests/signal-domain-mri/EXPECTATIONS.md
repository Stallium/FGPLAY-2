# Prepared private signal-domain MRI31 integration

**NOT EXECUTED.** Await root's verified v27+ receipt and accepted broker including SIGPIPE and core disarm barrier. Superseded v26 is rejected. This harness must not paper over a missing core barrier with global signal restoration.

The permanent executable compiles the actual broker C file, never bundles it into MRI. After install it snapshots every queryable kernel disposition and starts MAIN/peer observers with opposite USR1/USR2 baselines. MRI A/B run inside one exclusively leased native owner worker. The image's actual domain initializer receives ABI1 host callbacks (bind/unbind/wake/current/leases/real host pthread_create) before ENV/STDIO/Ruby initialization; enter binds that worker. ENV and STDIO are private and initialized before MRI.

All kernel slots must match that post-broker-install baseline throughout and after each session. MAIN and peer query their own masks, never restored. No global dispositions, ENV or STDIO restoration is called. The original helper's cleanupSession/restoreSignals/restoreSignalContext are deliberately bypassed. Only the MRI owner worker's mask/altstack are restored after domain leave.

Teardown: real Ruby cleanup (in-core worker+timer joins, disarm before VM destruct required) → block reserved signals on owner → native thread equality and exactly owner-only lease → dispose/TLS/zone → leave owner → owner context restore → zero leases → domain finish → broker finish → private STDIO destroy → strict resources → actual unload. The domain functions still use static module state and the permanent host table after zone disposal, not Ruby heap. Zero leases alone never admits unload. Thread equality is additional observable evidence; the core's joins must guarantee native completion. No code image unload is allowed on failed gates.

Fixture adds normal rescue and GC.compact data preservation to return/raise/kill/blocked pipe read cancelled/96 rapid workers/seven alive at cleanup/A-B globals. Existing STDIO contributes 80 checks including read, alias/dup, w+ create+truncate and private stderr. No Ruby Process.kill/Signal.trap self-signal semantics, no broken pipe, no physical fault injection. GC.compact may exercise Ruby's own GC implementation; no explicit signals are emitted by the fixture.

Limits: prepared pure MRI only, no VM execution until accepted build. No application/game/bindings/physical-device/performance acceptance. Sampling cannot exclude infinitely short mask mutations. Future process self-signal VM policy remains separate.
