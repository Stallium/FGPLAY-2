# Fixture nativo de creadores STDIO

`caller.c` sólo llama APIs Darwin ordinarias; `host.c` carga la DSO con RTLD_LOCAL y prueba cinco masks de slots0–2 en un child propio. Los FD del initializer se transfieren al adaptador; el host conserva duplicados independientes. Oracle fopen nativo del executable por alias/modo, no expectativas de otra libc. Recurso RLIMIT64 sólo en el child para fallos pipe nativo/promoción.

Cohorte aceptada: `output/bloque2-resume-2026-10-02/stdio-creators-native/promotion-run-3/receipt.json` y RESULTADOS.md. Dos fallos anteriores del fixture conservados en run1/run2. Pins producto/adapter/H/verifier en pins.json.

Para repetir esas fuentes congeladas, prepare una **carpeta output nueva** con copia de `pins.json` y `frozen` de la cohorte aceptada; ejecute `python3 Scripts/Support/isolated-mri-prototype/tests/stdio-creators-native/run.py <carpeta-nueva>`. El runner copia allí el fixture actual, valida los pins, compila todos los TU -Werror, inspecciona imports/exports, ejecuta plain primero y SAN sólo si pasa. No reutilice una carpeta con resultados existentes. Cambios de runtime requieren pins/cohorte explícitos nuevos.

No MRI/app/juego/device. No visibilidad transiente durante promoción, sandbox de FD ni cobertura de todos los creadores. No interposición global del host. ASan leak detector desactivado; conteo FD explícito en child. No TSan/concurrencia.
