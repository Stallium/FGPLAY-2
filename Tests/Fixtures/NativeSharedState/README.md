# SharedState / Font lifetime — directed native tests

Runner: `python3 Scripts/ios-engine/test-sharedstate-init.py --output NUEVA_RUTA`.

Extrae funciones **exactas** de ambos motores: SharedState init/fini/ctor/dtor, SharedStatePrivate ctor/lista/dtor y Font ctor/dtor. Compila campos reales de Private; sus tipos GL/audio/filesystem/font son stubs explícitos contados y Private::init es un stub de fallo. Exception y macros de fuente permanecen reales. La asignación de nombre/lookup de FontPrivate es un stub para elevar después de asignar p, no un test de TTF o de std::string real bajo OOM.

31 casos por motor/modo: doble fini/ciclos/doble init; cancelación rqTerm=true+Exception conservada; fallos newGlobalIBO/ensureSize/newSharedState/newPrivate/private-init/getScreen/FontinitDefaults/newFont/newFontPrivate/memberconstructor/defaultname/fontlookup. Fallos de métodos cubren Exception/std::runtime_error/std::bad_alloc/int desconocido; asignaciones memory sólo bad_alloc. Cada rollback completo permite nuevo inicio exitoso y vuelve a contadores a cero. Font lookup fallido conserva la instancia ya activa y no deja owners extra.

Orden: singleton/IBO/defaultFont vivos durante Private/member disposal; State se retira antes de Font y GlobalIBO se libera último. Ctor privado real inicializa screen/defaultFont=nullptr; sólo se leen tras construcción completa. Member-constructor falla en SharedFontState antes de publicar Private y no lee sus campos incompletos.

Resultado final:124 positivos (31×2 motores×plain/SAN),4 controles de comportamiento reconstruidos y4 controles estructurales de nullinitializer. Los controles de orden/guard salen antes de disposal inseguro; los estructurales nunca compilan/leen punteros indeterminados. Fuente exacta y diff de cada control preservados.

Evidencia: output/bloque2-resume-2026-10-03/sharedstate-init/native-run-2/receipt.json. El hook member-constructor usa SharedFontState, común a los dos motores.

No app/juego/MRI/SDL/GL/audio/TTF/filesystem real/sim/device. No se ejecuta cuerpo real Private::init ni el probe fopen/fclose. ASan/UBSan activos, LeakSanitizer desactivado; cada hijo≤20s. Scope de compilación completa iOS/sim corresponde a root, no a esta extracción.
