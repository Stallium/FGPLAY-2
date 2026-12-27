# Adaptador stdio: caller independiente

`interpose-probe.c` usa headers Darwin normales, sin macros ni inclusión del módulo. Se compila en un objeto independiente con -O2. `interpose-host.c` pertenece al executable host, nunca enlaza el módulo; carga sólo la dylib por dlopen/dlsym de initialize/stream/destroy/probe. `interpose-run.py --output NUEVO_DIRECTORIO` compila únicamente session-stdio-interpose.c (que incluye la base), jamás session-stdio.c por separado. Cada child tiene timeout15s y sólo temporales propios.

Dos variantes: plain y ASan/UBSan. Fixture verifica literal printf optimizada a puts (objeto con puts y SIN printf), fprintf(stderr), perror con errno preservado, getchar/scanf, raw read0/write1–2, fileno0–2, fstat privado, isatty ENOTTY, readv/writev, close/stdout-freopen, dup/dup2 sobre logicalstderr, fclose/stdout-freopen y flush de streams privados. Bytes exactos de cada salida/inicio; streams privados distintos a host.

Host captura pointers y bytes de FILE Darwin, bytes/stat de sus tres archivos, offsets/F_GETFD/F_GETFL; mantiene buffers host pendientes para detectar fflush(NULL) global accidental. Comprueba después de cada fase, destroy y dlclose que permanecen idénticos. Otra apertura host hecha durante la vida de imagen también conserva identidad, bytes, offset y flags. Child usa _exit para conservar buffers host pendientes sin un flush ajeno al módulo al salir. Sanitizadores detectan acceso/UB durante la prueba, no se declara LeakSanitizer de exit.

nm caller prueba binding de nombres ordinarios; dylib nm/dyld debe exportar sólo tres APIs y probe, sin imports/exports de wrappers locales. El enlace del runner restringe exports como un framework; evidencia adicional sin lista de exports verifica que -fvisibility=hidden y attributes del adaptador bastan por sí mismos (mismos objetos, enlace solamente).

No cobertura asumida: open/fopen arbitrario, fflush de FILE regulares, pselect, ioctl-noarg, fileno_unlocked, syscall18, concurrencia de destroy, MRI/app/dispositivo ni simulador. Estos archivos están separados de host.c/run.py de la cohorte prefijada de otro agente.

Resultados: output/bloque2-resume-2026-10-02/stdio-interpose/fold-discriminating-run/receipt.json y visibility-only-link-receipt.json. Primer intento retenido en first-run: IO/host positivo, pero gate de optimización insuficiente; FOLD_PROOF_LIMIT.md explica corrección de fixture, sin atribuirlo al adaptador.
