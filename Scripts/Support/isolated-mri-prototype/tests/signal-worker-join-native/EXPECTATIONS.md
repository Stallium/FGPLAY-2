# Preparación: join nativo propiedad de la imagen

No compilado ni ejecutado. Contrato final y autorización de ejecución pendientes de root. No cambios de producto, MRI o simulador.

## Runner más cercano

Reutilizar la arquitectura de tests/signal-domain-native/run.py y host.c: módulo REAL domain/actions/dispatch/mask en dylib hidden; caller.c como TU independiente con pthread.h normal; broker permanente únicamente en executable, API vía dlsym. Mantener este directorio separado: no modificar el runner histórico ni sus recibos.

El runner nuevo debe congelar todas las fuentes y declarar pins del contrato final. Un hijo descartable por caso, timeout externo 15 s, stop first failure, raw stdout/stderr por caso y salida nueva. Verificar imports/exports: pthread_create y pthread_join privados localmente enlazados, no exports ni imports libc en imagen; funciones fixture_image_* son sólo exports de tests. No imagen unload mientras algún join o destructor esté pendiente.

La cohorte dirigida se limita a seis casos plain. Los sanitizers del host reclaman slots fatales y el broker actual rechaza instalación sobre ellos: no desactivar sus handlers para forzar cobertura. Se podría mantener el control de startup ASan/UBSan/TSan del runner anterior, pero no atribuirle cobertura de los seis casos funcionales. Sin matriz de plataformas adicional salvo petición de root.

## Casos discriminantes

1. **returned-unjoined:** worker creado desde la imagen retorna el sentinel, su TLS host notifica retirada y la lease del child baja a 0; la primaria continúa con lease 1. Aun así disarm debe fallar EBUSY por el registro sin join. Se exige pending_workers=1 si se exporta diagnóstico. Join por la imagen recoge el sentinel, pending=0; disarm/leave/finish y unload pueden completarse. No confundir un flag de fin de destructor con salida completa de libpthread: el join es la prueba definitiva.
2. **tls-destructor-blocked:** el host crea un pthread_key con destructor de código HOST. Su trampoline host asigna ese key antes de entrar al trampoline REAL de imagen. El destructor señaliza entered, retira la lease si aún existe (callback host unbind en el mismo hilo), y espera una condition propia. Owner verifica child lease 0 pero pending=1; disarm/finish deben negar cierre. Un joiner host independiente invoca fixture_image_join, confirma invocación pero no retorno; el host libera el destructor, join retorna sentinel y se puede cerrar. Sin sleep como prueba de bloqueo: las condiciones prueban entered/released y una barrera bounded observa que no hubo retorno antes de release. El código del destructor y su contexto no pertenecen a la imagen. Joiner host se une antes de unload.
3. **successful-join-context:** crear/recoger sentinel desde worker propietario. Fijar errno a ENOENT, una máscara con USR1 bloqueado distinta de MAIN y cancelstate DISABLE. Tras create/join comparar errno, máscara, cancelstate exactos; no exigir normalización a ENABLE. Pending 1→0, disarm/leave/finish éxito y RTLD_NOLOAD ausente. Comparar también MAIN y peer host sin restaurarlos.
4. **foreign-join:** un pthread real creado por HOST, mantenido vivo con condición. Join vía imagen retorna ENOTSUP, conserva errno/máscara/cancelstate y no llama al join host ni espera/libera ese pthread. El host libera y une su propio hilo; el registro de imagen continúa vacío. Incluir pthread_self como handle ajeno sólo si root define ese contrato, sin provocar deadlock.
5. **failed-bind-joined:** callback bind del child retorna EPERM antes del código cliente. El host trampoline instala su key antes del bind. Child llega a destructor bloqueado y lease nunca se publica. Create de imagen se invoca en un owner host dedicado; mientras destructor bloqueado create no puede retornar EPERM todavía. El supervisor libera el destructor; create devuelve EPERM, contador de cliente=0, join host completado exactamente una vez y pending=0. Mantener el owner dedicado unido antes del cierre. La vía create-error EAGAIN sin pthread real se valida en el mismo caso sin TLS ni entrada de cliente; no inventar join si create no creó hilo.
6. **returned-pending-finish:** owner deja su lease tras worker retornado no unido; total leases=0 no basta para finish. Rechazo EBUSY sin éxito/unload. Reentrada owner cuando el estado aún está activo, join del child y cierre regular. Este caso acredita rechazo API; si el state activo ya provoca EBUSY antes de consultar pending, no atribuir ese fallo a la rama pending de finish. Disarm es la prueba positiva/negativa principal del nuevo registro. No mutar estado interno para forzar una rama inalcanzable.

## Seam necesario de root

- Nombre y tipo del diagnóstico pending_workers, si existe (preferible count exportado).
- Vtable final: callback HOST join real requerido para evitar que pthread_join oculto se recursione. ABI/size/pins definitivos; no asumir que continúa HostV1.
- Convención pthread_create/join: errno preservado y error-code POSIX, ENOTSUP para handles ajenos; cuál es la autorización del caller join (owner o cualquier caller host a la imagen).
- Failed-bind: confirmar join interno previo a retornar, y eliminación del registro sólo después del pthread_join real/TLS completo.
- Contrato de reentrada tras disarm rechazado y si finish rechaza estado activo antes de count.

Si join sólo permite owner, el test de TLS bloqueado invocará join desde ese owner dedicado y el supervisor host liberará el destructor. No debilitar ese contrato para acomodar la fixture.

## Oráculo y controles

Baseline previo congelado antes del cambio: el nuevo caller join enlazará a libc y disarm acepta child retornado con lease 0 sin join; ése sería negativo discriminante, sin descargar nunca esa imagen antes de recoger el hilo. No ejecutar baseline sin coordinación/pins. La fixture positiva debe exigir rechazo, no interpretar exit 0 como aislamiento.

Se preservan FD, slots kernel después de broker install, MAIN/peer masks, y cancelstate/errno del caller. TLS key de tests se borra sólo después de todos los joins. Los tests miden el registro y la terminación nativa completa; no prueban MRI/EngineHost/app ni fault recovery.
