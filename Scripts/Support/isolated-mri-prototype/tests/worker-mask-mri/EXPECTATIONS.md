# Pure MRI31 worker mask ownership

Two MRI A/B sessions run inside one dedicated native worker. MAIN and a second host pthread each observe their OWN mask by pthread_sigmask(query), with opposite USR1/USR2 baseline bits. They continuously sample and acknowledge stage checkpoints throughout initialization, Ruby thread operations, cleanup, zone disposal and actual image unloading. No MAIN/peer mask, STDIO or ENV is restored. Any observed mask difference fails candidate acceptance, even if a later call reverses it.

The legacy MRI helper restores dispositions and the altstack/mask of the MRI OWNER worker before zone disposal. This is explicitly separate from MAIN/peer and does not accept full signal isolation, fatal-delivery routing or libc-internal siglongjmp behavior. No actual fault/signal is emitted by this fixture.

Representative Ruby workers: return, raise+join/rescue, kill, blocked pipe I/O cancelled, 96 rapid workers, seven live at cleanup, fresh globals/constants in B. The unchanged STDIO fixture adds 80 checks across A/B, including w+ creation/truncation and host FILE preservation. Native FD/thread/TLS counts must return exactly before each dlclose, then NOLOAD/dyld require the image absent.

v25 is expected to preserve MAIN+peer. Prior v21 is an optional negative: if pollution occurs its mask result and exit9 are preserved, not waived. The negative may complete safely with worker-owned restoration only; observers never restore polluted MAIN/peer masks. Timings are sampling intervals/barriers, not performance data.
