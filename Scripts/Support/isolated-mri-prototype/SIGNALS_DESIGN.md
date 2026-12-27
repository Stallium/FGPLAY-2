# Contrato propuesto de señales — aún sin seleccionar en la app

Las disposiciones POSIX pertenecen al proceso. Guardarlas y escribirlas otra
vez al descargar Ruby pisa cambios ajenos y deja punteros a código descargable
durante la sesión. El inventario activo, incluido SDL y el OpenSSL que ya se retiró, está en
`output/bloque2-resume-2026-10-02/signals-inventory/`.

## Propiedad del host permanente

El candidato de arquitectura es un router compilado en el host permanente.
Reserva VTALRM para interrumpir I/O de trabajadores Ruby y BUS/SEGV/ILL para
despachar fallos síncronos del hilo que los produce. Su instalación ocurre una
sola vez al arrancar el host. No se instala/desinstala al cambiar de juego.

No se pretende encadenar arbitrariamente cualquier handler preexistente:
SA_RESTART y SA_ONSTACK son atributos del handler de kernel y no se pueden
elegir por destinatario al llamar después a otro handler. El candidato debe
rechazar una instalación si esos slots ya pertenecen a otro componente, y
detectar una sustitución posterior antes de admitir una sesión. Debe reservarse
explícitamente este contrato al integrar el host; no es un shim transparente
para cualquier proceso o SDK de crash reporting.

El router sólo llama una función de una imagen para un hilo registrado en esa
sesión. Un hilo sin sesión consume el VTALRM reservado; un fallo fatal sin dueño
conserva la terminación nativa. No se promete recuperar corrupción de memoria
de C ni continuar tras un fallo fatal del motor.

Cada registro y destructor pertenecen al host, nunca a la imagen descargable.
El registro se crea antes de inicializar Ruby en el hilo, y se retira en ese
mismo hilo cuando ya no puede ejecutar código de la imagen. No se puede
descargar mientras quede un registro activo. Un callback que hace longjmp no
debe dejar un contador de handlers que sólo se decrementaba al retornar.

La máscara y altstack son estado del hilo. Una sesión tiene una cesión exclusiva
de sus trabajadores, incluidos el trabajador principal reutilizado y los
nativos creados por Ruby. La restitución de máscara/altstack sólo pertenece a
esa cesión; no autoriza restaurar disposiciones de todo el proceso.

## Propiedad de la imagen

`sigaction` y `signal` de la imagen consultarán una tabla privada, inicialmente
DFL. La inicialización normal de MRI y las instalaciones temporales de la
barrera del GC quedan en esa tabla. Los handlers de kernel no contienen
punteros a MRI. El callback del router sólo consulta acciones privadas ya
publicadas de forma segura para un handler.

La publicación requiere especial cuidado: MRI31 cambia BUS/SEGV desde el
handler de compactación. No sirve un mutex que pueda quedar tomado al recibir
la señal, un seqlock que espere al escritor interrumpido, ni memoria liberada
mientras otro hilo puede estar leyéndola. Esto debe resolverse y probarse antes
de añadir interposición a una build MRI.

El `pthread_kill(..., VTALRM)` interno pasa por el host, que comprueba sesión y
destinatario registrados antes de enviarlo. La imagen no puede usar ese API
para despertar hilos del host o de una sesión distinta. `Signal.trap` y señales
autogeneradas se deben mantener en el dominio virtual de Ruby; registrar un
trap no concede propiedad de TERM/INT/USR1 del proceso de la app. Quedan por
concretar los casos default/fatal y llamadas de proceso no admitidas en iOS.

## Gates pendientes

1. Router nativo: instalación con conflicto, dominio por hilo, envío a sesión
   incorrecta, retiro, fallo fatal sin dueño y disposición permanente estable.
2. Acciones privadas: consulta/retorno de anteriores, máscaras, flags soportados,
   handler reentrante, barrera GC y ninguna asignación/liberación insegura allí.
3. MRI19/31: IO bloqueado → kill/cleanup, compactación, excepciones y señales
   autogeneradas; MRI18 usa además el candidato sin ITIMER_VIRTUAL ya probado.
4. A/B sin ninguna restauración global de señales en el helper; todas las
   referencias de hilos retiradas antes de dispose y unload.
5. Comprobar artefactos completos con extensiones y bindings. No se
   atribuye a ellos una política sólo porque el core nuevo compile.

Se ha escrito un primer candidato `app/session-signal-broker.{h,c}` con ese
contrato restringido. Está sin integrar; 18 pruebas nativas y un suplemento de tokens pasan, con el alcance de sanitizers limitado a rechazar/conservar sus handlers previos.
Una revisión detectó que `wake(self)` podía entregar un handler con longjmp
mientras el emisor tenía el mutex. La corrección en raíz bloquea las señales
reservadas antes de esperar o tomar cualquier lock y las restaura después de
soltarlo; se conserva un control negativo del candidato previo. Ahora existe un candidato de almacenamiento privado atómico, descrito abajo; aún no hay interposición ni conexión a MRI.

El lookup de TSD en el handler depende de Darwin, donde la implementación
pública de `pthread_getspecific` consulta directamente TSD. Se revisó la
[fuente primaria de Apple](https://github.com/apple-oss-distributions/libpthread/blob/main/src/pthread_tsd.c).
No se presenta como garantía POSIX portable ni como verificación de cada binario
de sistema en los dispositivos.

OpenSSL en dispositivo añadía un requisito anterior a Init_signal: el constructor
`OPENSSL_cpuid_setup` instalaba SIGILL y hacía siglongjmp en probes de CPU, y por
eso existía un CPUID diferido explícito. FGplay 2 ya no enlaza OpenSSL
(`Docs/FGPLAY2_OPENSSL_IOS.md`), así que ese requisito y el CPUID diferido
desaparecieron.

Este documento fija límites y requisitos; no acredita gates ni modifica el
loader ABI1. Las pruebas de juego quedan a cargo del usuario.

## Tabla atómica y despacho privado — candidatos posteriores

`session-signal-actions.{h,c}` almacena cada disposición completa en un atómico
ARM64 de 128 bits: handler, máscara de 32 bits y flags. Una lectura no espera a
un escritor interrumpido; exchange devuelve la acción anterior coherente. Take
consume SA_RESETHAND con CAS sin borrar una acción posterior de otro escritor.
No hay memoria publicada que requiera reclamación ni pins que un longjmp pueda
abandonar. Los asserts de ABI y lock-free rechazan targets no soportados; el
objeto optimizado debe conservarse sin imports de runtime atómico/locks.

`session-signal-dispatch.{h,c}` es el callback del broker para VTALRM/BUS/SEGV/ILL.
Aplica sa_mask y NODEFER y restaura la máscara al retornar. El siglongjmp con máscara guardada de libc Darwin tiene un límite observado:
puede modificar también la máscara MAIN;
no se le atribuye aislamiento por interponer sólo sigprocmask en otra imagen. Fallos de
máscara o flags incompatibles quedan registrados para rechazar reutilización.
Los handlers nativos del broker tienen flags fijos: se rechaza SA_RESTART y
ONSTACK para VTALRM; los fallos fatales siempre usan el altstack disponible del
trabajador. No se promete emulación POSIX transparente. RESETHAND no implica
NODEFER automáticamente, opción permitida por [POSIX actual](https://pubs.opengroup.org/onlinepubs/9799919799/functions/sigaction.html).

El nuevo perfil experimental `--signal-domain private` enlaza estos candidatos
mediante `session-signal-domain.c`; su aceptación MRI sin restauración global
está pendiente y no modifica la app. Faltan
registrar todos sus trabajadores, resolver señales virtuales de Ruby y
ejecutar cohortes sin restauración global.


## Política de SIGPIPE del host permanente

El caso MRI31 de pipe cerrado reprodujo terminación141 después de que Ruby
rescatase EPIPE y continuase. La entrega nativa de SIGPIPE no identifica una VM:
XNU puede dirigirla al proceso. Por ello el broker consume SIGPIPE nativo para
todos sus hilos desde la instalación controlada, conservando EPIPE como resultado
de I/O. Esta regla es permanente, no un guard que se instala/restaura por juego.
No se cambian flags de los descriptores ni fileglob compartidos por dup. Tampoco
se invoca un trap privado por una señal que pudo originar otra biblioteca/hilo.
`Process.kill(:PIPE, self)` usa la política VM y puede ejecutar el trap explícito.
La aceptación de este contrato del host es requisito de incorporación; sigue
rechazando handlers previos personalizados. Una disposición previa SIG_IGN es
compatible. El fallo y la cohorte posterior quedan separados en los recibos.

La política VM propia vive en `session-ruby-signal-policy.h`, seleccionada sólo
por el perfil privado de los tres MRI. Conserva sus parsers y mecanismos de
pendientes/interrupts: defaults INT/TERM son excepciones Ruby, IGNORE conserva
el descarte y las señales de otros procesos/grupos o controles nativos
reservados se rechazan. `ruby_cleanup` devuelve128+señal si una SignalException
no fue rescatada, sin reenviarla al proceso host. Se introduce disarm tras los
joins/finalizadores Ruby y antes de VM destruct. Los hooks C de at_exit del VM
pueden ejecutarse dentro de destruct, después de disarm; su uso en los bindings
finales debe respetar esta fase. No es un sandbox de llamadas C arbitrarias.

## Cierre por joins y comprobante de limpieza (v35/v36)

`session-signal-domain` registra cada pthread creado por la imagen y oculta
`pthread_join`. Sólo un join nativo completado retira el registro: la salida
del worker y el destructor de la lease del broker pueden preceder a otros
destructores TLS. `pending_workers` cuenta también workers terminados y joins
en curso. Disarm/finish rechazan pendientes; un join ajeno se rechaza, y un
fallo de join conserva el registro. No se usa el número global de hilos de
UIKit como prueba de propiedad. El worker principal permanente y callbacks
creados en otras imágenes siguen siendo responsabilidad del host.

El core publica `rpgmr_session_cleanup_complete` sólo en retornos posteriores
a finalizadores/joins y destrucción del VM (en18, finalización previa al
posterior arena-dispose). Un error Ruby puede devolver status1 y complete1;
un disarm EBUSY devuelve status1 y complete0, sin permiso de dispose/unload.
Las cohortes v35 incluyen ambas rutas en18/19/31. El getter es público y el
notificador de retorno es oculto; ningún caller host puede marcar la limpieza.

`app/session-runtime` concentra el orden de inicialización/retirada y restaura
sólo máscara/altstack del propietario. Ocho casos v35 aceptan su primera
versión; la ampliación posterior de carga dinámica requiere sus propios
recibos. No sustituye aún session-scope en el patch de app ni prueba que los
recursos/callbacks SDL/OpenAL/FFI del host hayan finalizado.
