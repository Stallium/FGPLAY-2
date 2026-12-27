# Loader ABI3: fixtures nativas dirigidas

Se compilan **sin extracción** los archivos reales session-image.cpp, session-runtime.cpp, session-streams.cpp y brokerC, con headers reales. CPP14/Werror. CoreFoundation real provee zona default; bridge options/paths/debugsink son stubs explícitos con strings owned y rutas absolutas temporales. Sin apps/MRI/SDL/juegos/simuladores/dispositivos.

Imágenes ABI3 sintéticas con execute/metadata/exportslifecycle. Enter/leave delegan bind/unbind al broker real V1; disarm exige una lease y pendientes0. ENV copia entradas explícitas; STDIO valida FDfresh>=3 y cierra; TIME/dynamic/TLS son mocks contables con guardas de orden. El mockexecute produce stdout binario conNUL ystderr, y estados cleanupcomplete/pending controlados. No se interpreta su execute como prueba MRI.

Matriz15casos: metadatosA→B sin begin/Ruby ysinTLSdispose; ABI2rechazado; observador GC obligatorio instalado antes de execute; imágenes con observador ausente u oculto rechazadas por dlsym y exportaciones verificadas mediante nm -gU; startupobligatorio/idempotente; versionpin; cierrecorrecto18/19/31; rollback dynamic/environment/time fallido; execute concleanupincomplete oworkerpendiente; quarantine nativa. Se comprueban mapping NOLOAD+dyld, contadores/order, restorecwdgate, stdio tags/NULsanitize y ausencia teardown ennegativos. Proceso nuevo por caso y _exit para evitar destructor global de una imagen bloqueada.

Frontera hostresources: normal exige rpgmrSessionCleanupComplete antes marcar destrucción de recursos sintéticos; mockdisposeTLS/time exigen ese marcador. Los negativos mantienen marcador0 ynoTIME/TLS/ENV/STDIO/dynamicdestroy/unload. Además inspección separada de session-app.patch exige execute→cleanupgate→rgssThreadShutdown→release. SDLhostresources reales no se ejecutan.

No ejecuta código de device. Plain conbrokerreal, sinASan quepuede reclamarBUS/SEGV antes delbroker. Las fuentes y binarios se fijan y comparan antes/después; fail-first, evidencia nueva sin sobrescribir históricos.
