# Funciones 13, 20 y 29: contrato de runtime y certificación

Este documento describe la implementación de:

- 13: toque directo sobre el juego en iPhone y iPad.
- 20: turbo universal controlado por la aplicación en iPhone, iPad y Mac.
- 29: orientación por juego en iPhone y iPad.

El criterio común es conservador: una preferencia guardada configura la
experiencia, pero nunca concede por sí sola una capacidad peligrosa. Cada
canal nativo publica su estado efectivo, cancela entradas al cruzar límites de
lifecycle y conserva el comportamiento anterior cuando faltan datos.

## 13. Toque directo

### Flujo

1. La vista UIKit del juego captura un único puntero primario.
2. Los controles SwiftUI superpuestos conservan prioridad.
3. El host envía `began`, `moved`, `ended` o `cancelled`, junto con un número
   de secuencia monotónico y coordenadas en puntos de la superficie.
4. El puente C valida contrato, finitud y secuencia.
5. mkxp-z convierte los puntos al viewport lógico real y publica un canal SDL
   separado de `SDL_TOUCH_MOUSEID`.
6. `Input.update` toma dos snapshots independientes: el estado de
   ratón/LBUTTON compatible con juegos existentes y los eventos semánticos
   inmutables con fase, secuencia, inicio, final y estado de drag.
7. El binding conserva movimiento, pulsación y drag reales para scripts de
   ratón, y los adaptadores semánticos traducen un tap terminado a selección y
   confirmación únicamente cuando la escena tocada lo admite.

La cola semántica nativa está limitada a 64 registros. Los movimientos de una
misma secuencia se coalescen y un `began` solo se acepta si queda reservada la
plaza de su `ended` o `cancelled`. Por ello, un tap completo recibido entre dos
frames RGSS no desaparece y una ráfaga no puede dejar LBUTTON atascado. El
reset de superficie elimina todos los eventos anteriores al límite y, si
existía una captura activa, publica únicamente su cancelación.

El enrutado Ruby aplica estas reglas:

- una secuencia y su acción solo se consumen una vez;
- start y end deben caer sobre el mismo objetivo y un drag nunca sintetiza
  `Input::C`;
- `SpriteWindow_Selectable`, `Window_Selectable` estilo VX y
  `Window_Selectable` RGSS1 original —incluido `index == -1` y sin
  `item_rect`— seleccionan primero el índice tocado y confirman después;
- ventanas, contenido, scroll y viewport se intersectan antes del hit-test;
  un viewport oculto, eliminado o inválido falla cerrado;
- los sprites respetan viewport, `src_rect`, `ox`/`oy` y zoom; rotaciones o
  escalas no representables no se aproximan;
- los métodos de mensaje top-level privados de `Object`, las variantes
  singleton y `Window_Message` conservan la ventana activa durante el polling.

REALIDEA añade adaptadores exactos para sus paneles de carga, sprites del menú
modular y flechas de bolsillo. También vuelve a ejecutar `$mouse.update`
después del snapshot nativo: el reemplazo anterior de `Input.update` por
`jupdate` era la causa de que el cursor quedara congelado después de la
pantalla inicial. Estos adaptadores solo se instalan si coinciden perfil,
índice, nombre, aridad y SHA-256 de las secciones reales. La fuente efectiva
se comprueba **después** de `patches.json` y justo antes de `eval`; una
modificación posterior no puede conservar un marcador certificado obsoleto.

El pulso LBUTTON heredado y el tap semántico conviven para no romper scripts
existentes. La deduplicación examina exclusivamente el tap terminal más
reciente, exige la misma coordenada entera y la ventana mínima de una frame que
necesita el `Game_Mouse` certificado de REALIDEA para observar release. Un
resultado `click? == false` no reclama el tap, y un ratón físico en otra
coordenada no se asocia con el historial táctil.

SDL conserva en paralelo sus eventos `SDL_FINGER*` internos para no destruir
multitouch ni futuras extensiones, pero el runtime actual no los expone a Ruby.
`SDL_TOUCH_MOUSEID` se descarta y REALIDEA solo observa el canal Mouse/LBUTTON
opt-in. Si una versión futura publica Touch a RGSS deberá incorporar identidad
UITouch/FingerID y deduplicación certificada antes de activar ambos canales.

El `began` solo se admite dentro del viewport lógico. Una vez capturado, el
drag puede salir del viewport y aun así recibe `ended` o `cancelled`. Esto evita
botones atascados cuando el dedo termina en una barra negra o fuera de la
superficie.

### Cancelaciones obligatorias

Se cancela el puntero al:

- desactivar la preferencia;
- abrir ajustes o el editor de controles;
- pausar, ir a segundo plano o perder foco;
- cambiar geometría, escala u orientación;
- desmontar la superficie;
- cerrar o reiniciar el motor.

La función es opt-in y se guarda por UUID de juego. Un archivo ausente,
corrupto o de esquema desconocido vuelve a desactivado y conserva una copia
diagnóstica.

Cada sesión escribe un log nativo persistente en el runtime privado del juego.
Se conservan únicamente `native-runtime.log` y
`native-runtime.previous.log`, excluidos de backup, con un máximo de 2 MiB por
sesión. Al alcanzar el límite se escribe un único marcador de truncación y se
desactiva también el fast path del logger. Las filas `DIRECT_TOUCH` incluyen
secuencia, fase, coordenadas RGSS/iniciales y drag; las filas Ruby identifican
adaptador, objetivo, índice y si la acción fue consumida o deduplicada.

El gate de presentación publica desde MainActor un token nativo opaco que
combina estado deseado y generación. El cierre marca admisión y solicita el
drain sin esperar a Metal. El worker adquiere después el gate de presentación y
revalida ese token bajo un mutex corto justo antes del commit; ese mutex nunca
se conserva durante una espera de GPU. Así, un `foreground` encolado o ya
iniciado no puede volver a admitir frames o punteros después de un `inactive`
más nuevo, MainActor no entra en ciclo con una mutación de `CAMetalLayer` y un
callback obsoleto tampoco puede borrar el diagnóstico vigente.

### Validación específica

- Tap rápido entre dos frames RGSS.
- Drag dentro-fuera-dentro del viewport.
- Cancelación durante pausa y rotación.
- Fit, fill, Retina y las cuatro variantes teléfono/tableta y
  horizontal/vertical.
- Escenas de REALIDEA que leen ratón real, además de menús que solo usan
  teclado.

`Scripts/ios-engine/run-direct-touch-rgss-e2e.sh` instala temporalmente un
fixture RGSS1, habilita el toque para su UUID y exige capturas más traza nativa
de un tap y un drag en las coordenadas RGSS esperadas. El runner preserva y
restaura el juego, toque, orientación y directorio completo `GameRuntime` del
fixture: un consentimiento Turbo de una build anterior no puede mostrar una
alerta sobre el frame ni convertir un test de toque en un falso negativo.

## 29. Orientación por juego

Cada UUID guarda una de estas políticas:

- `preferLandscape`
- `preferPortrait`
- `followDevice`

Horizontal es el valor de migración y el fallback seguro. iPhone excluye
vertical invertido; iPad lo admite. Al salir del juego se restaura la máscara de
la biblioteca.

La aplicación solicita la geometría a la `UIWindowScene` activa y propaga la
misma política desde el controlador raíz. En vertical, el contenedor nativo
ocupa toda la superficie disponible y el framebuffer 4:3 se ajusta sin
deformarse. Los layouts verticales ya existentes siguen siendo independientes
de los horizontales.

La persistencia es atómica y externa a la carpeta importada del juego. Sustituir
o restaurar el contenido del título no cambia silenciosamente su preferencia.
Al salir de una pausa o cerrar ajustes se rearma explícitamente el presupuesto
de publicación de la misma geometría: mantener un modal abierto no puede agotar
los reintentos y dejar para siempre métricas antiguas o el toque cerrado.

## 20. Turbo universal

### Modelo temporal

Los únicos valores representables son milésimas exactas:

| Nombre | Valor |
| --- | ---: |
| Normal | 1000 |
| x1,25 | 1250 |
| x1,5 | 1500 |
| x2 | 2000 |

No se cambia `Graphics.frame_rate` ni se presenta el juego a una frecuencia
ficticia. Cada `Graphics.update` sigue siendo un tick de simulación, pero el
runtime lo agenda uniformemente a `FPS nominales × factor`; solo una fracción
determinista de esos ticks presenta un frame, de modo que la salida visual
permanece en los FPS nominales.

El runtime mantiene:

- reloj monotónico real para lifecycle, watchdog y telemetría;
- reloj lógico escalado para `Graphics.delta`: intervalo real medido
  multiplicado una sola vez por el factor efectivo;
- agenda racional entera para repartir los intervalos de simulación y las
  presentaciones sin deriva de coma flotante;
- presentación no bloqueante durante cualquier factor mayor que ×1, para que
  VSync no agrupe los ticks fraccionarios de ×1,25 o ×1,5;
- valor solicitado y valor efectivo independientes.

Así, en un segundo real se ejecutan 40/50/60/80 ticks para un juego nominal de
40 FPS en ×1/×1,25/×1,5/×2, se presentan 40 frames y la suma de
`Graphics.delta` es 1/1,25/1,5/2 segundos lógicos. Esto acelera por igual
scripts basados en frames y scripts basados en delta, sin aplicar el factor dos
veces.

El primer tick después de arranque, pausa, cambio de factor o pérdida de fase
usa exactamente `1 / FPS nominales` como delta lógico. La agenda se rebasa y
descarta toda deuda: nunca intenta recuperar un bloqueo o una rotación mediante
una ráfaga de ticks.

VSync externo solo puede actuar como reloj en ×1 cuando el objetivo coincide
exactamente con el refresco de pantalla. Al activar turbo, el motor exige un
swap interval no bloqueante y todos los ticks pasan por la agenda racional. Si
la plataforma no puede instalarlo, esa misma generación se confirma como ×1 y
la app rechaza la activación. Al volver a ×1 se restaura la política de
presentación original; si esa restauración no puede confirmarse, el limitador
interno a ×1 sigue siendo el reloj seguro.

iOS/iPadOS usa un bridge enlazado con un ledger de generaciones. El setter
espera hasta 100 ms a que `Graphics` instale esa generación exacta y el getter
solo devuelve el valor realmente aplicado; una solicitud obsoleta no puede
confirmar una más nueva ni ejecutar un tick intermedio.

En una salida orgánica iniciada por el propio juego, el teardown no espera a un
`Graphics` que ya ha sido destruido: bajo el mismo mutex invalida cualquier
generación pendiente, publica solicitado/efectivo/readback en ×1, despierta a
los waiters y solo entonces emite el callback de motor terminado. Toda
solicitud posterior a ese límite se degrada también a ×1.

macOS envía `applyTimeScale` al helper. El host exige primero un evento `state`
con secuencia y generación aplicadas y después un ACK terminal con esos mismos
valores. La UI no publica el factor como efectivo antes de ambos. Un watchdog
de un segundo solicita ×1 de emergencia; si tampoco puede confirmar ese reset,
termina el helper para que no pueda seguir acelerado fuera del control de la
app. Un valor inválido, readback malformado, helper antiguo, evento obsoleto o
pérdida del canal falla cerrado.

Antes de admitir ese flujo, el host envía al helper un desafío aleatorio de
256 bits por stdin. El helper captura **la configuración que realmente ha
aplicado**, no una aproximación reconstruida por Swift, y devuelve
`runtime_config_attestation_v1` en registros de control troceados. El host
exige esquema, propósito, desafío, secuencia de comando, generación estricta,
índices de chunk consecutivos, longitud total y SHA-256 exactos. Un duplicado,
salto, cambio de bytes, respuesta tardía o registro de control intercalado
revoca la confianza para toda la sesión.

La representación canónica nativa usa el algoritmo
`rpgmr-native-runtime-config-v1` e incluye el mapa `Config.raw` normalizado,
todos los valores efectivos de RGSS, renderer, pacing, resolución y escalado,
rutas, dependencias, preload/postload, audio, red, fuentes, bindings y JIT. Las
rutas se convierten en tokens estables (`$GAME`, `$RUNTIME`, `$HELPER`,
`$SAVE`); cada dependencia consumida queda ligada a una identidad sellada. Una
ruta externa que no pueda clasificarse y sellarse hace que la atestación sea
no certificable.

Certified/EXP establecen una baseline sellada durante el arranque. Universal
la establece, con el juego ya pausado, antes de crear la copia que concede la
admisión. Cada activación de un factor mayor que ×1 exige un nuevo desafío
`preflight` cuya representación y SHA-256 sean idénticos a esa baseline; el
`state` y el ACK de la escala deben citar además la generación y huella de esa
atestación. Mientras turbo está activo, el helper vuelve a capturar su
configuración y dependencias cada dos segundos. Si detecta una mutación, emite
una atestación de revocación y restaura ×1 desde el propio motor.

### Audio

La política v1 certificable es `mutedOutput`. Al entrar o salir de turbo, la
ganancia maestra de OpenAL realiza una rampa de 50 ms. Los streams siguen vivos:
no se reabren, no se altera su pitch y no se promete time-stretch.

`normalOutput` existe en el modelo para investigación, pero el contrato v1 lo
rechaza. Un juego que use la posición de audio como estado de gameplay no puede
certificarse con la política v1.

### Admisión universal elegida por el usuario

La ausencia de un certificado ya no oculta el control. La aplicación ofrece
una vía universal, separada de las vías certificada y EXP:

1. el usuario abre los ajustes **durante una partida**;
2. lee y acepta que acelerar un juego no certificado puede alterar eventos,
   vídeos, temporizadores o scripts propios del título;
3. la aplicación envía una pausa correlacionada, exige tanto `paused=true` como
   el ACK con el mismo `commandSequence`, revalida ×1 y obtiene del helper una
   baseline de su configuración nativa efectiva;
4. la aplicación crea y verifica por hash una copia de seguridad de las
   partidas; si el juego todavía no ha creado datos mutables, registra ese
   estado de forma explícita;
5. solo después publica el control Turbo de la aplicación.

Elegir un factor no equivale a aceptar el riesgo. Preferencia, consentimiento,
copia y admisión de la sesión son estados distintos. Un archivo ausente,
corrupto, de esquema futuro o no confirmado por lectura posterior vuelve a
desactivado sin borrar el original diagnóstico.

El backup no empieza por el mero hecho de haber escrito `pause` al pipe. Un
estado de pausa antiguo, un ACK sin estado, un estado sin ACK, una secuencia
distinta, un timeout, `resume` o `stop` invalidan el waiter y fallan cerrados
sin crear la copia. El helper emite una confirmación correlacionada nueva
incluso si ya se encontraba pausado, para que una respuesta de otra orden no
pueda autorizar la admisión.

La vía universal admite ×1,25, ×1,5 y ×2, siempre con audio silenciado. No
afirma que el juego sea compatible ni necesita un certificado por título o un
`content-lease`; sí conserva el setter nativo, readback/ACK, atestación de la
configuración efectiva, watchdog y todos los resets a ×1. La certificación
sigue siendo la evidencia para declarar un juego seguro, no el permiso para
que el usuario vea el botón.

En macOS, la baseline Universal no degrada silenciosamente el contrato de
Certified/EXP ni fabrica un lease: fija el directorio real del juego mediante
un witness de proceso y aplica SHA-256 a cada entrada consumida por la
configuración. Un lease incompleto nunca puede hacer fallback a esta vía. El
SHA del helper y el archivo `mkxp.json` se comprueban además antes de la copia y
de nuevo, tras devolver el foco, inmediatamente antes del preflight.

En iPhone/iPad el consentimiento queda asociado al UUID del juego y se
confirma mediante escritura y lectura del almacén de la app. En macOS la
admisión universal queda ligada al lanzamiento en curso y a la copia verificada
que la armó; cerrar el helper invalida esa admisión.

En iPhone/iPad un consentimiento persistido no inicia la copia mientras el
motor todavía está en `.launching`. La app espera de forma acotada y cancelable
durante un máximo de 60 segundos al primer `.rendering`, y solo entonces
adquiere la pausa nativa. Si Ajustes se abre durante la carga, bloquea el input
pero deja que el juego publique ese primer frame; una reconciliación idempotente
solicita la pausa de Ajustes en cuanto el frame existe, incluso si SwiftUI
coalesció la notificación de fase. Esa reconciliación usa el mismo presupuesto,
una sola tarea por presentación y una generación que invalida tareas antiguas;
no crea bucles ni reintentos infinitos. Background, cierre, teardown, fallo o
timeout antes de ese punto no crean backup. Los mismos estados se revalidan
antes y después de copiar: una copia que terminó durante un límite de lifecycle
se conserva, pero no arma Turbo.

### Controles

- Alternar es el modo predeterminado, con ×2 como factor inicial.
- Mantener pulsado sigue disponible como preferencia por juego.
- La UI muestra factor solicitado y efectivo.
- El turbo del host no simula Tab, Alt ni otra tecla RGSS.
- Un botón de mando puede asignarse a `HostControlAction.appTurbo`.
- La asignación del host elimina cualquier asignación del mismo botón al juego,
  evitando una activación doble.

En macOS, el helper conserva la inyección normal de acciones del juego y emite
la captura física al host. El host es quien aplica el certificado y solicita la
escala. En iOS/iPadOS la separación se realiza antes de inyectar scancodes.

### Resets de seguridad

La escala vuelve a x1 mediante una nueva generación —también cuando ya parecía
estar en ×1— en:

- arranque y teardown;
- pausa, ajustes y cierre;
- background, pérdida de foco y cambio de escena de la app;
- cancelación del gesto;
- desconexión o reselección del mando que activó turbo;
- modo de bajo consumo en iPhone/iPad;
- estado térmico serio o crítico.

Si un reset ×1 adelanta a un `preflight` de turbo que ya estaba en vuelo, el
host conserva una lápida correlacionada por secuencia y desafío exactos. La
respuesta antigua se valida completa contra la baseline vigente antes de
descartarla; jamás puede completar el turbo ni sustituir el reset. Repetir el
mismo reset mientras su ACK está pendiente es idempotente y no reinicia su
watchdog. Incluso si el transporte presentara el ACK ×1 antes del final del
`preflight`, solo se absorbe esa respuesta exacta; una huella cambiada,
respuesta malformada o correlación distinta revoca la atestación. No se permite
reactivar turbo hasta consumir la lápida.

La certificación v2 no intenta adivinar escenas Ruby por nombre. Exige que el
informe declare `certifiesWholeRuntime: true`; si guardar, cargar, vídeo,
batalla u otra escena no es segura, el título no se presenta como certificado.
La vía universal sigue disponible tras el aviso y la copia, pero nunca cambia
ese estado de compatibilidad ni convierte la elección del usuario en evidencia.

## Vía certificada fail-closed y anclaje de confianza

Ubicación:

- iOS/iPadOS:
  `FGplay 2.app/TurboCertification/<perfil>-ios.json`
- macOS:
  `FGplay 2.app/Contents/Resources/TurboCertification/<perfil>-macos.json`

No se leen aprobaciones desde Documents ni Application Support. Los informes
forman parte de los recursos sellados de la aplicación. En macOS se valida
además todo el bundle con código anidado, modo estricto y todas las
arquitecturas, y se exige el Team ID oficial `LW2LT28Z7R`. Una copia re-firmada
por otro equipo no convierte un JSON añadido por terceros en una aprobación.

Un informe solo concede sus factores si coinciden todos estos campos:

- `schemaVersion`: `2`
- identificador exacto del perfil;
- plataforma y backend;
- SHA-256 del contenido completo del juego;
- SHA-256 del motor enlazado o helper;
- SHA-256 de la build host;
- algoritmo `rpgmr-turbo-runtime-config-v1` y SHA-256 de la configuración
  efectiva de pacing, Ruby, renderer, scripts gestionados, red y audio;
- factores concretos aprobados;
- `audioPolicy: "mutedOutput"`;
- `nativeControlStrategy: "hostOnly"`;
- `certifiesWholeRuntime: true`;
- SHA-256 del paquete de evidencias;
- fecha ISO-8601.

El fingerprint de configuración tokeniza las rutas absolutas y omite UUID de
sesión, digest del witness, inode y `ctime` efímeros, pero incluye cualquier
campo efectivo que pueda cambiar el comportamiento: reloj lógico, VSync, frame
skip, renderer, variante Ruby, orden de preload/postload, parches, política de
red o audio. La identidad estable del contenido sí permanece incluida. En
iOS/iPadOS esa identidad se calcula desde el runtime enlazado. En macOS, el
valor certificable se deriva **exclusivamente** de la representación canónica
devuelta por el helper:

```text
rpgmr-turbo-runtime-config-v1(
  nativeAttestationSchemaVersion = "1",
  nativeCanonicalRepresentation = <JSON canónico exacto>
)
```

El fingerprint Swift calculado durante la preparación queda solo como
diagnóstico y nunca autoriza turbo en Mac.

Para macOS, el contenido de las vías certificada y EXP se ejecuta desde un
`content-lease/Game` inmutable dentro del runtime de la sesión. El lease se
materializa únicamente cuando existe un certificado candidato firmado cuya
huella de juego coincide con la fuente, o cuando la campaña se ejecuta con
`RPGMR_CERTIFICATION_CANDIDATE=1` o `RPGMR_CERTIFICATION_STRICT=1`. Un perfil
reconocido sin candidato sigue usando su carpeta fuente normalmente; por tanto,
esta protección no cambia silenciosamente juegos ni sidecars existentes.

Cada lanzamiento que use lease copia y calcula la identidad antes de abrir el
motor, sella el árbol, publica un witness independiente y regenera el runtime.
`gameFolder`, cwd, `Game.ini`, scripts y cualquier parche procedente del juego
se resuelven contra el lease. Antes de cada turbo, el host valida el marcador,
parent real, identidad esperada, flags/permisos inmutables y witness. El helper
no confía en ese valor exportado: vuelve a inventariar recursivamente el lease
al arrancar y exige coincidencia bit a bit. El witness nativo cubre para cada
entrada la ruta NFC relativa, tipo, `dev`, inode, tamaño, `ctime`, modo y flags,
además del marcador y de la identidad de juego. La baseline efímera queda
fijada durante todo el proceso y se vuelve a comprobar antes de turbo y cada
dos segundos mientras ×1,25, ×1,5 o ×2 está activo. Por tanto, renombrar o
reemplazar el directorio exterior `content-lease`, incluso por una copia con
los mismos bytes, cambia inode/ctime y revoca la sesión. Esto sustituye el
rehash completo del juego desde el host cada dos segundos: la inmutabilidad del
lease protege el contenido y la atestación nativa vigila las dependencias que
el motor consume. Cualquier fallo restaura ×1 y bloquea nuevas activaciones
hasta relanzar.

En iOS/iPadOS, la huella host usa `rpgmr-ios-host-code-v1`: inventaría de forma
canónica todos los Mach-O reales de la raíz de la app y de
`Frameworks`/`PlugIns`, rechaza rutas ambiguas o binarios malformados y excluye
únicamente los blobs `LC_CODE_SIGNATURE`. Se calcula sobre el bundle instalado,
no se confía en que una huella de fuentes describa el binario que Xcode terminó
enlazando. `rootSourceFingerprint` se conserva como dato diagnóstico de
trazabilidad, pero no concede turbo.

La huella de motor es `linkedNativeArtifactSetFingerprint`: enlaza el árbol
completo de fuentes, headers, shaders, recetas, flags, toolchain y SDK con los
SHA-256 exactos de `mkxp18-merged.o`, `mkxp19-merged.o` y
`mkxp31-merged.o`. Cambiar un `.cpp`, sustituir un objeto o enlazar un conjunto
incompleto invalida el informe.

En macOS, la huella de motor es el SHA-256 completo del helper seleccionado. La
huella host usa `rpgmr-macos-host-code-v2`: inventaría de forma canónica
`Contents/MacOS` y `Contents/Frameworks`, rechaza rutas ambiguas o Mach-O
malformados y excluye únicamente los blobs `LC_CODE_SIGNATURE`. Esto evita un
círculo entre el informe y la firma exterior sin dejar fuera el código
ejecutable.

No se incluye ningún certificado aprobatorio de fábrica con esta
implementación. Por tanto, instalar el código no marca Turbo como seguro ni lo
activa automáticamente en ningún juego. El usuario sí puede habilitar la vía
universal desde los ajustes de una partida después del aviso y de la copia
verificada. La campaña física y el informe exacto siguen siendo los gates para
publicar la etiqueta de compatibilidad certificada.

Validación estructural y contra evidencias:

```sh
Scripts/validate_turbo_certification.rb \
  --certificate /ruta/pokemon_realidea-ios.json \
  --platform iOS \
  --backend linkedMKXP \
  --profile pokemon_realidea \
  --game-sha256 <sha256> \
  --engine-sha256 <sha256> \
  --runtime-config-sha256 <sha256> \
  --host-app "/ruta/FGplay 2.app" \
  --evidence /ruta/evidencia.zip
```

`--host-app` calcula la huella del código del bundle real con el algoritmo
específico de la plataforma: v1 para iOS/iPadOS y v2 para macOS. Fuera de
`--structure-only`, el validador exige expectativas externas para plataforma,
backend, perfil, juego, motor y host, además del paquete de evidencias; un JSON
autoconsistente no puede aprobarse a sí mismo. También exige la huella de
configuración calculada sobre el lanzamiento que se certificó.
`--structure-only` solo sirve para revisar una plantilla y no autoriza su
empaquetado. El sello `certifiedAt` debe ser ISO-8601 UTC terminado literalmente
en `Z`; offsets equivalentes como `+00:00` se rechazan para conservar una única
representación canónica. Tanto el publicador como el runtime exigen exactamente
los 15 campos del esquema, rechazan claves JSON repetidas, campos desconocidos,
factores duplicados o ×1 y limitan el documento a 65.536 bytes. El contrato
positivo y sus rechazos principales se pueden comprobar con:

```sh
ruby Scripts/test_turbo_certification_validator.rb
```

La secuencia de
publicación es:

1. construir y firmar exactamente la app y sus helpers;
2. calcular las huellas y ejecutar la campaña;
3. producir un informe por plataforma con el hash del paquete de evidencias;
4. introducir el informe en `Resources/TurboCertification`;
5. realizar la firma exterior final con la misma identidad oficial;
6. repetir validación de firma, huellas e informe sobre el artefacto final.

No se debe volver a firmar un helper después de generar su huella.
`package_mkxp_helpers.sh` es el único propietario de esa firma final: después
actualiza y verifica `executableSHA256` contra el ejecutable embebido ya firmado.
La pasada exterior excluye todo `Resources/MKXP/**`, vuelve a verificar la
coincidencia antes y después de firmar el host y también dentro del ZIP y DMG.
Así, ni el metadata ni `engineSourceFingerprint` cambian por accidente después
de la campaña. La huella de código host, al excluir solo el blob de firma, debe
coincidir antes y después de la firma exterior final.

Después de calcular `engineSourceFingerprint` o iniciar una campaña no se
vuelve a ejecutar `build_release_artifacts.sh`, `package_mkxp_helpers.sh` ni
ningún `codesign` sobre `Resources/MKXP`. El informe se introduce en **esa
misma app congelada** y solo se vuelve a firmar el contenedor exterior; después
se repiten las comprobaciones de SHA y firma anidada. Reconstruir para añadir el
JSON invalida la campaña aunque las fuentes no hayan cambiado.

## Matriz mínima de certificación por juego, plataforma y factor

Cada factor requiere evidencia separada en iPhone físico, iPad físico y Mac
cuando corresponda:

1. Tres arranques fríos.
2. Mapa, diálogo, menú, transición, batalla y retorno.
3. Diez ciclos x1 -> turbo -> x1 sin pausa residual.
4. Hold, toggle, toque cancelado y mando desconectado.
5. Guardar, cerrar, relanzar y cargar; comparar inventario y hashes de saves.
6. Background/foreground, bloqueo, Control Center, foco y orientación.
7. BGM, BGS, ME y SE; rampa, underrun y recuperación.
8. 60/120 Hz y pacing propio de juegos de 40/60 FPS; medir la separación entre
   ticks y probar el rechazo a ×1 cuando no se pueda desactivar VSync.
9. CPU, memoria, batería y estado térmico.
10. Comparación A/B de movimiento, RNG, encuentros, temporizadores,
    animaciones e input repeat.
11. Prueba negativa de cualquier turbo propio del juego.
12. Confirmación visual de requested/effective y de cada reset a x1.
13. Juego basado en frames y juego/escena basada en `Graphics.delta`; comprobar
    tiempos reales y lógicos con tolerancias publicadas.
14. Carga sostenida, frame largo, suspensión y reanudación; confirmar que no
    existe catch-up burst.
15. Comando obsoleto, ACK perdido, canal roto y helper cerrado; confirmar
    rollback o terminación fail-closed.
16. En Mac: duplicar/reordenar chunks, cambiar `mkxp.json`, scripts o una
    dependencia entre baseline y preflight, y alterar el witness del lease;
    cada caso debe impedir turbo o restaurar ×1.

Un fallo en cualquier punto elimina ese factor del informe. Un cambio en juego,
motor o build host invalida automáticamente el certificado anterior.

## Matriz física adicional de toque y orientación

Para toque directo se certifican por separado iPhone e iPad, horizontal y
vertical, Ajustar y Rellenar cuando estén disponibles, Retina y 60/120 Hz:
tap ultrarrápido, mantener, drag dentro-fuera-dentro, final fuera del viewport,
Pencil, ratón físico simultáneo, toque sobre cada control superpuesto, pausa,
ajustes, background, rotación y cierre. En REALIDEA se recorren todas las
escenas que leen coordenadas o `VK_LBUTTON`, no solo el menú inicial.

Para orientación se prueban las tres políticas por juego, cambio desde
biblioteca y durante una sesión, restauración al salir, relanzamiento,
errores de `requestGeometryUpdate`, Split View y Stage Manager en iPad. iPhone
nunca admite vertical invertido; iPad sí. Toda mutación geométrica debe cancelar
el puntero y forzar una generación ×1 antes de publicar el nuevo viewport.
