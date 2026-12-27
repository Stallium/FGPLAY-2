# MRI aislado: prototipo experimental

Este documento conserva las etapas de desarrollo del backend. Desde la entrega
52 se integra mediante el [builder de sesiones iOS](../../../Docs/COMPILAR_SESIONES_IOS.md),
incluida la entrega 58; las notas de versiones previas que indican «sin integrar»
describen su estado histórico. El esquema original de Xcode sigue siendo distinto
de esa construcción integrada.

`build.py` recompila cores MRI18/19/31 y enlaza dylibs arm64 para iOS 16.0 con el toolchain Xcode configurado. `--platform iphonesimulator` es el valor por defecto; `--platform iphoneos` selecciona SDK, archivos y extensiones de dispositivo. No enlaza la app, instala ni ejecuta juegos. Requiere la caché configurada explícita: `Dependencies/sources/{ruby18,ruby19,ruby}` y `Dependencies/build-iphonesimulator-arm64/lib` con extensiones/ssl/crypto y archives legacy con mkxp_setjmp_arm64.o.

Primero validar, sin escribir ni compilar:

```sh
python3 Scripts/Support/isolated-mri-prototype/build.py --dependencies-root '~/Library/Caches/RPGMakerRunnerIOS/EngineBuild/empo-app/ios/Dependencies' --output /tmp/rpgmr-isolated-mri-new-run --dry-run
```

Para crear sólo copias parcheadas y Makefiles retargeteados, usar `--prepare-only`. Para el build completo autorizado, retirar esa opción y elegir **otro destino nuevo**. No reutiliza una carpeta previa. Destino fuera del checkout y caché, sin espacios/`:`/expansiones Make. No ejecuta make clean/install. Clona mediante cp-cR, verifica hashes BEFORE/AFTER de `source-fingerprints.json`, aplica patch-p1 sin fuzz, elimina objetos/archive iniciales sólo de copias y ejecuta make-j3 con targetcore explícito. MRI18 usa CFLAGS+RPGMR_RUBY18_ZONE;31 usa CFLAGS_NO_ARCH+RPGMR_USE_PTHREAD_TLS;18 y 19 añaden RPGMR_SESSION_DIRECT_FREE (free directo a la zona de sesión);todos force-include del header copiado.

Los parches/header/zone/dispose/fingerprints se congelan en `output/inputs`; el recibo guarda SDK/compiler, hashes de entradas, fuentes modificadas, Makefiles, cores/dylibs y archives reutilizados, comandos/logs y comprobación de conservación de originales. Se retira dmyext.o de cores nuevos y se extrae el setjmp propio de MRI18 del archive de la plataforma seleccionada. Para MRI19 se compila `session-setjmp19.S`: sus saltos `__setjmp`/`__longjmp` corresponden a las APIs C `_setjmp`/`_longjmp` sin restauración de señales. El thunk anterior saltaba a `setjmp`/`longjmp`, alterando la máscara del hilo principal en la prueba de worker. Enlace: force_load core + zone/dispose + extensiones estáticas cacheadas + ssl/crypto/resolv/z/CoreFoundation. No recompila extensiones con el allocator del prototipo; conservar esa limitación al evaluar aislamiento.

El resultado mecánico `built` no prueba que descarga, hilos, memoria o reinicio funcionen. Eso requiere el harness MRI independiente autorizado. No acredita aislamiento de mkxp/app, sesiones multijuego ni mejora de rendimiento físico. Ante SHA diferente falla cerrado, conserva salida/logs y exige revisar fuente/parche; no regenera hashes automáticamente.

La revisión v7 de MRI31 retira el registro de diagnóstico de asignaciones alineadas. Ese registro tenía un límite de 8192 entradas y sólo se usó para localizar pérdidas en versiones anteriores; la versión actual no introduce ese techo de memoria ni su coste de recorrido. Conserva la liberación de heaps y de stacks arm64 mediante stack.base. Ya no llama a OPENSSL_cleanup: FGplay 2 no enlaza OpenSSL (`Docs/FGPLAY2_OPENSSL_IOS.md`). `--versions 31` permite reconstruir sólo el core cambiado, conservando explícitos los recibos de las otras versiones. Este prototipo todavía no se enlaza en el proyecto de producción.

La revisión MRI19 v6 añade esa corrección del thunk y redirige el callback `strdup` de encoding.c al asignador por VM. Un macro de función no interceptaba el puntero de función sin paréntesis: quedaban tres cadenas de 16 bytes por sesión. Las pruebas antes/después y la cohorte ampliada de 41 VM documentan ambas correcciones; no son evidencia de la app con bindings gráficos.


## App privada reproducible

`app/prepare.py` copia las fuentes a un destino nuevo, aplica el parche revisado mediante hashes antes/después, incorpora el host permanente y genera un proyecto Xcode. El producto usa **com.alvarito.fgplay2.sessionaudit / RPGMR Session Audit**, sin entitlements CloudKit ni grupos de datos de la app principal. No modifica el proyecto de producción ni instala nada. Requiere un árbol de artefactos con `Dependencies/` y `ANGLE/`, como `.build/ios-engine` del checkout; la caché de Dependencies sola no es suficiente.

```sh
python3 Scripts/Support/isolated-mri-prototype/app/prepare.py \
  --output /tmp/rpgmr-private-session-new \
  --engine-artifacts "$PWD/.build/ios-engine"
```

Compilar primero `RPGMRNativeHost` y la app/esquema `RPGMakerRunnerIOS` en ese destino, usando `SYMROOT=<snapshot>/HostProducts` y `OBJROOT=<snapshot>/HostObjects`. Para pruebas UI, completar `build-for-testing` **antes** del paso final de empaquetado. `build-bindings.py` recibe `--snapshot`, `--platform` y `--mri18-build`, `--mri19-build`, `--mri31-build` con recibos de cores compatibles. Recompila los bindings incluso si sólo cambiaron cabeceras; nunca se acepta sólo el mtime del `.cpp`. Enlaza las tres imágenes contra el host de esa misma plataforma.

`app/finalize.py` incorpora `SessionFrameworks` o `DeviceSessionFrameworks`, calcula la identidad experimental y conserva un recibo de hashes/comandos. Recibe `--snapshot`, `--platform`, `--identity-template` (identidad válida con capabilities conocidas) y `--receipt` nuevo. Para `iphoneos`, exige `--sign-identity`, firma frameworks y app conservando sus entitlements, y verifica la firma completa. La identidad experimental no equivale a la atestación estándar de objetos merged. No añadir tokens desconocidos al enum Swift de capabilities: fallarían antes de entregar el juego al motor.

La revisión del host selecciona y fija la imagen Ruby de forma atómica; un fallo nativo después de empezar conserva la imagen cargada y bloquea nuevas sesiones, porque no está probada la quiescencia de sus hilos. Los fallos terminales del launcher también bloquean reentrada. El cierre manual libera recursos con una sección crítica separada que no reabre presentación; su validación integrada se registra aparte. La restauración global de ENV/señales sigue siendo una política experimental, sin garantía de concurrencia con cambios externos.

Compilación, firma, instalación, ejecución y descarga física son comprobaciones distintas. Ninguno de estos scripts instala, cambia la biblioteca personal ni demuestra por sí solo compatibilidad de los juegos.


## Frontera de cwd del host (prototipo14)

`app/host-directory.h` captura después de la selección y antes de SDL/config. El patch restaura después del cierre de renderer/SDL y antes del callback final, exigiendo `resourcesShutdown_`, quiescencia RGSS y `!imageStarted`. Un fallo conserva la cuarentena; el destructor no cambia cwd. Compilado como host nativo arm64 de iphoneos/iphonesimulator, sin app14 instalada. Los tests de header, loader y métodos extraídos están documentados en `app/tests/README.md` y `output/bloque2-resume-2026-10-02/host-directory/README.md`.

El guard no aísla chdir durante una sesión ni sustituye la política global pendiente de ENV/señales/stdio. Dev/ino detecta un FD reemplazado por otro objeto; no una reapertura del mismo directorio ni close/reuse concurrente. Es obligatoria la propiedad del FD privado. El usuario asumió las pruebas jugando; estas comprobaciones nuevas sólo usan fixtures técnicas, compilaciones e inspección.

## Perfil de tiempo y locale privados (v31/v32, 3 de octubre)

`--time-context private` requiere `--signal-domain private`, que a su vez exige
STDIO privado, máscaras del worker y scheduler cooperativo18. (En dispositivo
exigía además el CPUID Apple explícito de OpenSSL, que ya no existe.) El perfil incorpora timezone IANA fijado, formatter
Darwin adaptado, locale_t propio y símbolos libc locales ocultos. Los defaults
TZ/locale deben suministrarse explícitamente, después de ENV/STDIO y antes de Ruby.
El cierre debe ocurrir después de Ruby/joins y antes de ENV/zone.

Las builds puras v31sim y v32device están construidas con fuentes/inputs intactos
y todos sus gates de enlace pasan. La build device no se ejecutó ni instaló.
Las cohortes nativas Mac del formatter, ASCII y lifecycle pasan; la cohorte MRI
del nuevo perfil se registra aparte. No basta este resultado para quitar el
rechazo de build-bindings ni para adoptar el perfil en session-image.cpp.

[Contrato, evidencia y límites](TIME_LOCALE_DESIGN.md). La distribución incluye
la [atribución del formatter](vendor/darwin-strftime/ACKNOWLEDGEMENT.txt), software
desarrollado por la Universidad de California, Berkeley.
