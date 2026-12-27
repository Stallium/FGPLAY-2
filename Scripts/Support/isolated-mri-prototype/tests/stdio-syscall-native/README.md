# Rechazo explícito syscall / __syscall

Caller TU separado enlazado dentro de una dylib privada real. `syscall(int,...)`
usa prototipo ordinario SDK (supresión local de deprecation sólo en calls del
test); `__syscall(quad_t,...)` usa la declaración signed64 de MRI19/31, con
asserts de tamaños. Calls: SYS_close con int fd y SYS_getpid **sin variádicos**.

El FD objetivo>=3 es un archivo nuevo del host-fixture, separado de los tres
FDs nuevos de namespace. El candidato debe retornar -1/ENOTSUP en ambos ABI,
mantener bytes/inode/flags/offset y no ejecutar el syscall nativo. Host0–2 nunca
se reemplazan, se verifica metadata y flags intactos. Cleanup exige FD count
estable y NOLOAD vacío.

Plain y ASan/UBSan, dos hijos ABI cada uno, límite externo15 s. Negativo reconstruido
contra el trio congelado previo a syscall: mismos caller y asserts; sólo puede
cerrar ese FD propio del fixture, nunca stderr/stdin/stdout ni usuario. Se
conserva stdout como evidencia del cierre y syscall getpid nativo. No MRI ni
app. Tres objetos adapter con -Werror Mac/iOS/sim; iOS nunca ejecutado. Verificador
actual congelado exige símbolos fopen/pselect y ambas variantes syscall.

`run.py --output <directorio-precongelado-unused> --old-frozen <trio-pre-syscall>`

No se repiten pruebas select ni se pretende sandbox para FDs arbitrarios.

Reporter final en buffer: ningún write a host0–2 antes de sus asserts. Primeros
dos intentos conservados fallaban al comparar stdout después de escribir el log:
libc-only reprodujo F_GETFL 1→65537 con F_GETNOSIGPIPE 0→0. No atribuir ese bit a
NOSIGPIPE ni ese fallo de prueba al módulo. El log se emite sólo tras comparar.
