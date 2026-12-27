# Opciones host owned: prueba nativa hermética

El runner congela siete fuentes de producto y extrae **fragmentos exactos**: globals/mutex, getter owned/apply, selector limiter, helper framebuffer, net refresh, lectura diagnostics/resampler con normalización lowercase y asignaciones de attestation. No replica la implementación del getter o apply. Getter C++ debe estar antes del bloque extern C de app_bridge; el runner comprueba esa frontera textual. El TU completo lo compila root por separado.

Stubs declarados: setters de engine fuera de estos cinco campos (sin efectos), getter fingerprint constante, TargetConditionals que selecciona rama iOS en compilación Mac, contexto mínimo de attestation. No renderer/OpenAL/SDL ni código de juego, app, simulador o hardware. Se prueban selectores de opciones de esos consumidores, no creación real de dispositivos/audio ni canonical builder completo. cpp14 + Werror.

Cada variante CLI comprueba: defaults; applyNULL sin cambio; perfil/resampler8192bytes copiados después memset+free de caller; snapshots retenidos A→B→A; camposNULL normalizados/vacíos preservados; framebufferRealidea512×384 frente stock640×480; limiter/diagnostics/resampler/net; attestation construida desde copiaA sigueA después publicarB. Dos readers hacen8000lecturas totales mientras writer publica4000tuplasA/B completas, y sólo admiten A o B. Strings fuente de estas publicaciones concurrentes son constantes; no se permite mutación simultánea de un buffer prestado al apply.

Rama RPGMR_DYNAMIC_SESSION: hostENV de cinco keys fixture no cambia con apply; un thread HOST sustituye cuatro y borra perfil, y esa mutación sigue intacta durante más publicaciones. Consumer selectors iOS continúan usando snapshotA, no ENVHOST. Rama legacy iOS separada: adapter sigue escribiendo las cinco keys normalizadas como antes. No se enumeran valores del entorno personal ni se restaura environ.

Plain, ASan/UBSan y TSan ×private/legacy =6variantes. Control negativo adicional remueve **únicamente en la extracción** assignment audioDiagnostics; el oracle de tupla owned debe fallar exit42. Este control no modifica producto y no representa una versión publicada.

Run1 conservado: macro iOS redefinida en builtinsMac causó Werror antes casos; se corrigió el selector fixture con -U/-D. Run2 conservado: privatePASS y legacyWerror por helpers test privados sin usar; se limitaron helpers por #if. Run3PASS corresponde a bridge previo al movimiento del getter fuera de externC. La cohorte posterior guarda SHA nuevo separado; no reescribe historia.

Foundation: se ajustaron guardas de fuente para exigir consumidor snapshot móvil y mantener ENV legacyMac, flags/ranking audio y dimensiones. swiftc parse es comprobación sintáctica; XCTest queda a la consolidación root. El contrato de reset/generation continúa en fixtures existentes y **no se ejecuta en esta extracción**. Tampoco certifica dictionary guestENV, adopción de backend aislado o coherencia de campos fuera de las cinco opciones.

Uso: `python3 Scripts/Support/isolated-mri-prototype/tests/owned-host-configuration/run.py --output output/bloque2-resume-2026-10-02/owned-host-configuration/NUEVA-COHORTE`. Carpeta nueva obligatoria, primero fallo conserva evidencia. Nada de MRI/apps/dispositivos.
