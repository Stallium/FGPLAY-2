# Archivo Scripts técnico, header real

`test-script-archive.py` incluye script-archive.h real (idéntico en ambas engines), Exception real y zlib del sistema. Ruby3.4 crea payloads comprimidos con Zlib; la API C real decode usa inflate streaming. Casos pequeños controlan 4096/8192, formato sin coerción, filas congeladas, metadatos/UTF8/binario, fallos de publicación y trazas que ven el archivo completo.

Los seams de makeString/array dup/store sólo inyectan un raise Ruby antes de la API real. Publication y vector Source pertenecen al caller nativo; NativeOwner con std::string observa scope afuera de rb_protect. No callback propietario C++ agregado. GC.stress y finalizadores están separados, con observación de GC activo.

También se extrae sin cambios el bloque validate→preparación→publish→catch real de cada caller. Debug y normalizadores son dependencias explícitas simuladas; perfil certificado ausente y normalizadores legacy no-op. Dos throws nativos del seam comprueban los catch reales. Esto no prueba normalizadores certificados completos, preloads, evaluación, filesystem, MRI18/19/31 ni apps/juegos/sim/dispositivos.

Un trace_var que eleva puede dejar el global actualizado: se exige que observe filas completas y que el input permanezca intacto, sin prometer rollback. Se preservan todos los intentos y pins. ASan/UBSan no instrumenta la biblioteca Homebrew MRI; LeakSanitizer desactivado y timeout15s por hijo.

Suplemento `--cases consume-success consume-second-failure consume-store-failure consume-trace-failure`: comprueba que la primera fuente nativa ya está vacía al construir la segunda cadena Ruby; éxito libera ambas, fallo de la segunda conserva sólo sus bytes y fallo de store conserva bytes no comprometidos. Los nombres y normalizaciones siguen disponibles. No mide RSS ni demuestra una cota total de memoria.
