# Native asctime/ctime boundary

Run from the repository root with a new output directory:

```sh
python3 Scripts/Support/isolated-mri-prototype/tests/asctime-native/run.py --source output/bloque2-resume-2026-10-02/asctime-native/source-candidate-1 --output output/bloque2-resume-2026-10-02/asctime-native/new-run
```

The runner verifies frozen input hashes, copies actual ENV/locale/TZ/formatter/time modules and both vendors, compiles caller.c as an independent ordinary-header TU, and binds its time imports image-locally. The separate driver keeps normal Darwin libc calls as the oracle. Every child receives fixture-only environment (TZ=UTC0/LANG=C), initializes empty private ENV followed by time defaultGMT-2 and localeC. One extra ctime child uses es_ES.UTF-8 to check English names.

Plain and ASan/UBSan: 24 asctime/asctime_r calendars, three ctime/ctime_r epochs, and three simultaneous threads with condition-based gates to check distinct stable internal ascii/calendar buffers. Reentrant outputs have exactly26 bytes plus outer guards. Overflow returnsNULL/EOVERFLOW without changing caller bytes. The internal form is compared against Darwin's larger internal form. Year and field extremes, invalid weekday/month, epoch-1/0/2024 are bounded synthetic inputs.

ctime expected values use public Darwin gmtime(epoch+7200)+asctime for fixedGMT-2; the host remains UTC0 and its libc signature is checked before/after. No setlocale mutation is needed. Release occurs after joins, NOLOAD is checked after close, but lifecycle/admission matrices are not repeated. Six objects (adapter/caller×Mac/device/simulator) compile-only with Wall/Wextra/Werror. No MRI, VM, app, simulator/device execution or game. ASan/UBSan only; no general concurrency or sandbox approval.

Behavior reference: [Apple Libc asctime.c, pinned commit](https://raw.githubusercontent.com/apple-oss-distributions/Libc/c5a3293354e22262702a3add5b2dfc9bb0b93b85/stdtime/FreeBSD/asctime.c). It distinguishes the caller-owned26 bytes from the larger internal buffer, formats fixed English names, and uses %Y to avoid year addition overflow. The probe uses public libc, not that private source as a compiled oracle.
