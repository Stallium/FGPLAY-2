# Contratos del runtime

## Propiedad y aislamiento de datos

`AppPaths` resuelve todas las rutas propiedad de la aplicación desde una raíz inyectable. En producción, la raíz predeterminada es:

`~/Library/Application Support/RPGMakerRunner`

Los tests unitarios deben inyectar una raíz temporal o definir `RPGMR_APP_SUPPORT_ROOT`; no leen ni escriben estado real. Los harnesses de certificación pueden leer `library.json` para localizar un juego y hashear snapshots externos before/after únicamente como guard de inmutabilidad. Runtime, saves, diagnósticos, HOME, temporales y raíces XDG de la ejecución siempre son aislados, y ningún harness escribe en el Application Support real.

| Contenido | Ruta relativa a la raíz |
| --- | --- |
| Biblioteca | `library.json` |
| Bookmarks | `bookmarks.json` |
| Copias gestionadas | `ImportedGames/` |
| Saves por juego | `Saves/<gameID>/` |
| Overlay y configuración de ejecución | `Runtime/<gameID>/` |
| Diagnósticos | `Diagnostics/` |
| Informes de certificación | `Certifications/<gameID>.json` |

El runtime no corrige directamente los assets ni los archivos `mkxp.json`/`mkxp.conf` originales del juego. La configuración generada, los aliases y los parches de compatibilidad pertenecen al overlay. Los saves de `nativeMKXP` se aíslan por `gameID`.

## `CompatibilityKit`

- Persiste y migra la biblioteca de `GameRecord`.
- Detecta XP, VX, VX Ace, MV y MZ mediante los marcadores del proyecto.
- Usa `RuntimeBackend.nativeMKXP` como backend de producción RGSS.
- Decodifica el valor histórico `legacyRGSSHelper` como `nativeMKXP`, pero toda escritura nueva usa `nativeMKXP`.
- Puede reconocer los cinco perfiles Pokémon y asignarles estado `candidate`; la presencia de nombre o assets nunca concede `certified`.
- Materializa perfiles y scripts de compatibilidad en el directorio de runtime. Un parche debe estar limitado al juego y perfil que lo necesitan, no activarse globalmente “por si acaso”.

Un juego guardado con el antiguo backend `nativeXP` se abre con `nativeMKXP`.

## Helpers `mkxp-z`

El bundle de recursos contiene una variante por ABI Ruby:

```text
MKXP/
  ruby18/
    metadata.json
    mkxp-z.app/Contents/MacOS/mkxp-z-arm64
  ruby19/
    metadata.json
    mkxp-z.app/Contents/MacOS/mkxp-z-arm64
  ruby30/
    metadata.json
    mkxp-z.app/Contents/MacOS/mkxp-z-arm64
```

Cada `metadata.json` declara al menos el ejecutable real, la arquitectura, la modalidad de firma y el `sourceStamp`. Todas las variantes deben proceder del mismo snapshot sellado de `ThirdParty/mkxp-z` y compartir el mismo `sourceStamp` v2, que incluye contenido, bits ejecutables y destinos de symlinks relevantes.

El contrato de empaquetado exige:

- Mach-O thin `arm64`, sin etiqueta “universal” engañosa;
- dylibs autocontenidas y resolubles mediante el RPATH permitido;
- SoundFont y recursos requeridos presentes;
- probes de frame pacing presentes;
- firma desde componentes internos hacia el bundle exterior;
- auditoría estricta con cero errores y cero warnings.

`dev` admite firma ad hoc. `release` requiere una identidad Developer ID explícita. La disponibilidad del código de firma no implica que existan en la máquina credenciales de distribución o notarización.

## `RGSSRuntimeKit`

- Genera la configuración efectiva dentro de `Runtime/<gameID>`.
- Selecciona `ruby18`, `ruby19` o `ruby30` según el perfil y registra cualquier fallback como diagnóstico.
- Inyecta rutas separadas para saves, temporales, scripts de compatibilidad y diagnóstico.
- Resuelve rutas de assets con diferencias de mayúsculas/minúsculas, Unicode NFC y aliases latinos conocidos desde una caché virtual; no crea copias ni symlinks dentro de la carpeta del juego.
- Un asset ausente o no decodificable debe producir un diagnóstico accionable. Un bitmap vacío o un overlay invisible no cuenta como éxito visual.

El pacing nativo usa deadlines monotónicos absolutos, reancla el reloj tras retrasos superiores a un frame y limita el spin final a 0,25 ms. La salida de instrumentación expone p50/p95/p99 y separa, cuando están disponibles, render, swap, espera y gaps de script. La persistencia de diagnóstico se realiza fuera del camino crítico del frame.

### Interruptores de los scripts del motor

- `$fgplay_freeze_animated_autotiles` (postload `pokemon_tilemap_fix.rb`; booleano, por defecto `false`, se define solo si no existe). Con `true`, el `CustomTilemap` de Essentials v13–v18 deja de repintar los autotiles animados (agua y lava estáticas, menos CPU en dispositivos lentos). Se consulta en cada llamada, así que puede cambiarse en caliente. Hoy no lo activa ningún juego ni código nuestro.

## Ciclo de vida de una sesión RGSS

El cierre público es `stop(reason:) async`. El estado pasa por `stopping(reason:)` y las llamadas concurrentes comparten la misma operación de cierre.

El launcher debe esperar ese cierre al:

- cerrar la sheet del juego;
- seleccionar otro juego;
- eliminar el juego;
- reemplazar la sesión;
- terminar la aplicación;
- manejar un fallo de runtime.

La secuencia de apagado intenta primero la terminación cooperativa de la aplicación, después `SIGTERM` para el helper y su árbol/grupo de procesos y, solo si siguen vivos, `SIGKILL`. También cancela watchers, pipes, tareas de diagnóstico y audio. El contrato operativo es que no quede un proceso `mkxp-z` propiedad de la sesión después de tres segundos.

`terminate()` existe únicamente como wrapper de compatibilidad para código que aún no puede hacer `await`; los flujos normales deben usar `stop(reason:)`.

## Diagnósticos

Los diagnósticos se almacenan por juego en NDJSON y se compactan de forma atómica. La política de producción conserva como máximo 20 MB y las 20 sesiones más recientes por juego.

La telemetría de rendimiento debe ser muestreada y estructurada. El resumen de sesión incluye renderer, variante Ruby, perfil y helper, además de FPS efectivos, p50/p95/p99 y contadores de frames >33/50/100 ms cuando el runtime los emite. Los breadcrumbs de scripts se muestrean para evitar que el propio logging provoque tirones.

Los probes Ruby publican mediante `System.telemetry` a una FIFO nativa acotada, asíncrona y no bloqueante. En el instante de aceptación, el productor nativo añade `producer_mono_us` mediante `std::chrono::steady_clock` y una `telemetry_seq` monotónica; la persistencia posterior no puede alterar el tiempo medido. En macOS la admisión se decide con el tamaño real del registro ya envuelto, incluida la nueva línea, y nunca con una reserva teórica: así se conserva la escritura atómica dentro de `PIPE_BUF` sin rechazar probes válidos. La certificación estricta ordena por secuencia y calcula escenas, ventanas de pacing e input con ese reloj del productor, por lo que un atasco del consumidor no simula un tirón ni oculta un stall real. El transporte termina con un marcador END íntegro. Un reloj ausente o regresivo, reset de frame, overflow, `[[MKXPZ_TELEMETRY_DROPPED]]`, discontinuidad, `[[MKXPZ_TELEMETRY_END_FAILED]]` o un END ausente/inconsistente invalida la evidencia automatizada. El parser conserva líneas y UTF-8 fragmentado hasta EOF; stderr se reserva para logs nativos que no forman parte del stream certificado.

## Certificación

`GameCertificationReport` es la única prueba durable que puede autorizar `certified`. Contiene:

- `GameCertificationFingerprint`: hashes de juego, perfil, helper y app;
- `GameCertificationEvidence`: arranques, smoke, recorrido manual, duración, checkpoints y capturas;
- `GameCertificationMetrics`: FPS, percentiles, hitches, input, duración estable, memoria y espera activa;
- resultado `pending`, `failed`, `passed` o `invalidated`, fecha y motivo de invalidación.
- `GameCertificationArtifactAudit`, generado exclusivamente después de releer y hashear los artefactos reales.

Un informe autoriza la certificación solo si el resultado es `passed`, las evidencias están completas, las métricas alcanzan los umbrales estrictos, el fingerprint actual coincide exactamente y la auditoría de artefactos está completa. Los informes antiguos o construidos únicamente con booleanos se siguen decodificando, pero no pueden autorizar `certified`. Cambiar el contenido relevante del juego, el perfil, el helper o la app invalida la certificación.

`GameCertificationReportAssembler` consume un manifiesto de ensamblado schema 2, el seed original de campaña, tres o más `smoke-report.json` schema 7 con sus bindings, un manifiesto manual schema 2, diagnósticos y capturas. Las rutas pueden ser relativas al manifiesto. Antes de emitir un informe `passed`:

- recalcula por contenido el fingerprint de `Data`, `Graphics`, `Audio`, `PBS`, fuentes, películas, scripts, plugins y configuraciones del juego; del árbol completo del helper (ejecutable, dylibs, SoundFont, preloads, metadata y firma); y del bundle completo de la app;
- el auditor Ruby reproduce los bytes NFD que Foundation expone para rutas de macOS, de modo que nombres Unicode canónicamente equivalentes —por ejemplo `Pokémon`— no generan falsos cambios entre el seed Swift y el guard hermético;
- compara el SHA-256 declarado del seed, cada smoke, binding, perfil por ejecución, diagnóstico manual y captura contra sus bytes reales;
- exige que gameplay, smokes y recorrido manual compartan el mismo `campaignID`, fecha de creación, versión/build de la app y fingerprint completo;
- exige `run` y `launchID` únicos, tres arranques válidos y una sesión automatizada continua de al menos 600 segundos respaldada por el intervalo de timestamps de pacing del propio smoke report;
- exige el objetivo exacto por perfil; para Iberia, Titán y Ópalo exige además movimiento horizontal sostenido y al menos 40 ACK visibles caminando y 40 corriendo, sin diferencias entre intentos, ACK y líneas raw;
- deriva de los NDJSON hasheados al menos 1200 segundos manuales reales, verifica los launch IDs y las fechas de las capturas, y exige todos los checkpoints de título, mapa, menú y combate/evento;
- agrega las métricas de forma conservadora y rechaza valores ausentes, inconsistentes o por debajo de los umbrales estrictos.

Un archivo inexistente, un hash inventado o evidencia temporal insuficiente produce error; nunca se degrada silenciosamente a un informe aprobado.

La ruta operativa está bajo **Diagnóstico avanzado → Evidencia de certificación**. El usuario selecciona el manifiesto JSON; la app obtiene scope de seguridad, ejecuta el assembler, exige que el `gameID` coincida con el juego seleccionado y vuelve a comparar el fingerprint contra el estado que está ejecutándose antes de persistir. Un fallo conserva el juego como candidato.

### Materialización de una campaña

La campaña estricta exporta automáticamente `seed/certification-seed.json` schema 2 y `seed/profile-payload.json` en la primera ejecución larga de cada juego. El seed procede de la propia app y contiene UUID/fecha de campaña, versión/build, fingerprints y rutas que el coordinador volverá a comprobar; no deben escribirse hashes a mano. Los formatos antiguos se decodifican para invalidar estados históricos, pero no autorizan una certificación nueva.

Crear una identidad una sola vez y pasarla tanto a gameplay como a strict:

```bash
CAMPAIGN_ID="$(uuidgen)"
CAMPAIGN_CREATED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
```

1. Copiar `Docs/certification-manual-checklist.example.json` al directorio del juego, sustituir todos los placeholders y registrar el recorrido real de 20 minutos. Mantener `passed=false` hasta completar todos los checkpoints.
   `notes` puede ser una cadena o una lista de cadenas; el generador conserva
   el orden y une la lista con saltos de línea para emitir siempre el `String`
   que decodifica `GameCertificationManualManifest`.
   El identificador de la sesión manual se obtiene del diagnóstico aislado o real con:

```bash
ruby Scripts/rpgmr_certification_manifest.rb latest-launch \
  "$HOME/Library/Application Support/RPGMakerRunner/Diagnostics/<gameID>.ndjson"
```
2. Copiar inmediatamente los diagnósticos NDJSON que contienen los launch IDs manuales al directorio de evidencia. Generar el manifiesto manual, que relee y hashea capturas, diagnósticos y seed:

```bash
ruby Scripts/rpgmr_certification_manifest.rb manual \
  BuildArtifacts/CertificationStrict/<campaign>/<gameID>/seed/certification-seed.json \
  BuildArtifacts/CertificationManual/<gameID>/checklist.json \
  BuildArtifacts/CertificationManual/<gameID>/manual.json \
  BuildArtifacts/CertificationManual/<gameID>/diagnostics/*.ndjson
```

3. Ejecutar el harness de gameplay con la misma app Release. Su informe debe probar menú/input, creación de save, cierre, relanzamiento y presencia del save recargado:

```bash
Scripts/rpgmr_gameplay_harness.sh \
  --game <gameID> \
  --campaign-id "$CAMPAIGN_ID" \
  --campaign-created-at "$CAMPAIGN_CREATED_AT" \
  --app-bundle "BuildArtifacts/Release/FGplay 2.app" \
  --report-root "BuildArtifacts/CertificationGameplay/<campaign>"
```

Ejecutar después las tres pasadas strict con exactamente la misma identidad:

```bash
Scripts/rpgmr_certification_smoke.sh \
  --game <gameID> --runs 3 --strict-certification \
  --campaign-id "$CAMPAIGN_ID" \
  --campaign-created-at "$CAMPAIGN_CREATED_AT" \
  --app-bundle "BuildArtifacts/Release/FGplay 2.app" \
  --report-root "BuildArtifacts/CertificationStrict/<campaign>"
```

4. Unir el seed, el manual, el `gameplay-report.json` verde y los tres smoke reports. El script deriva los contadores de calidad; no acepta valores de hitches, input o memoria introducidos manualmente:

```bash
ruby Scripts/rpgmr_certification_manifest.rb assembly \
  BuildArtifacts/CertificationStrict/<campaign>/<gameID>/seed/certification-seed.json \
  BuildArtifacts/CertificationManual/<gameID>/manual.json \
  BuildArtifacts/CertificationGameplay/<campaign>/<gameID>/gameplay-report.json \
  BuildArtifacts/CertificationManual/<gameID>/assembly.json \
  BuildArtifacts/CertificationStrict/<campaign>/<gameID>/run-{1,2,3}/smoke-report.json
```

Un informe schema 7 puede volver a derivarse desde la evidencia cruda de su
misma campaña schema 2 usando el título exacto del seed, diagnósticos, muestras
de proceso, ventana, `input-probe.log` y binding original:

```bash
for run in 1 2 3; do
  ruby Scripts/rpgmr_smoke_report.rb --rederive-strict \
    "BuildArtifacts/CertificationStrict/<campaign>/<gameID>/run-$run" \
    "BuildArtifacts/CertificationStrict/<campaign>/<gameID>/rederived/run-$run/smoke-report.json"
done
```

La re-derivación rechaza sobrescribir el original, cualquier diferencia distinta
de `gameTitle`, un seed/binding de otra campaña y todo hash que no coincida. Los
smokes schema 6 o anteriores y seeds schema 1 históricos se conservan como auditoría, pero no
pueden reciclarse para autorizar la Release actual.

5. Importar `assembly.json` desde **Diagnóstico avanzado → Evidencia de certificación**. El assembler vuelve a hashear juego, perfil, helper, smoke reports, gameplay report, app, manual y capturas antes de permitir `passed`.

Validación rápida de las herramientas:

```bash
ruby Scripts/rpgmr_smoke_report.rb --self-test
ruby Scripts/rpgmr_certification_manifest.rb --self-test
ruby Scripts/rpgmr_seed_save_copy.rb --self-test
bash -n Scripts/rpgmr_certification_smoke.sh
Scripts/rpgmr_gameplay_harness.sh --self-test
Scripts/rpgmr_pid_ownership.sh
```

El recorrido automatizado de input, save y reload se ejecuta por separado mediante `Scripts/rpgmr_gameplay_harness.sh`; su contrato y sus límites están descritos en `Docs/gameplay-harness.md`. Un resultado verde del harness aporta evidencia al manifiesto, pero por sí solo no certifica un juego.

## Suite hermética

La suite normal se ejecuta con `Scripts/run_hermetic_tests.sh`. El runner crea Application Support y temporales exclusivos, exporta `RPGMR_APP_SUPPORT_ROOT` y falla aunque XCTest termine en verde si detecta cualquier nodo modificado bajo el Application Support real. `AppPaths` aplica además un sandbox temporal por proceso cuando detecta XCTest y no se inyectó una raíz.

Las pruebas opcionales con fixtures de juegos reales no contienen rutas personales. Solo se habilitan mediante `RPGMR_TEST_POKEMON_Z_FIXTURE`, `RPGMR_TEST_IMPORTED_GAMES_FIXTURE_ROOT` o `RPGMR_TEST_POKEMON_Z_SAVE_FIXTURE`, apuntando siempre a copias desechables preparadas para pruebas.

## `HTMLRuntimeKit`

- Lanza MV/MZ desde un `LaunchRequest` con root y entrypoint, servidos desde `runner-file://game`.
- Los juegos corren en modo navegador, como los exports web y móvil de MV y MZ: el adaptador no define `require`, `process` ni `nw`, así que `Utils.isNwjs()` es falso. Un shim NW.js a medias rompe el arranque (`nw.Window.get()`, `nw.App.argv`, `process.mainModule`) y el guardado (`require("fs")`).
- Cada juego tiene su propio `localStorage` y `localforage` (`HTMLSaveStore`), guardados como archivos en `Saves/<gameID>`. Las ranuras usan el nombre y el contenido del modo local de MV/MZ en PC (`file1.rpgsave`, `global.rmmzsave`…); el resto de claves va a `web/<espacio>/` en JSON con su clave.
- La primera vez copia lo que el juego tenía en el almacenamiento WebKit que antes compartían todos los juegos MV/MZ: solo lee, añade lo que falte sin sustituir nada y deja `.fgplay-web-storage-imported`. Las claves de MV no llevan id de juego y se copian todas (MV ya oculta las ranuras de otros juegos); de MZ solo las de su `$dataSystem.advanced.gameId`.
- `window.NWJSApi` (`saveFile/getFile/removeFile`) guarda en `Saves/<gameID>/<clave>.json`.
- Los ajustes (F1, ⌘,) pausan frames, temporizadores y audio, y el mando solo llega con el juego en marcha. `HTMLRuntimeAdapterTests` lo ejecuta en un WKWebView con los juegos de `Tests/Fixtures/HTMLRuntime`.

Este shell se mantiene compilable, pero MV/MZ quedan fuera de la certificación jugable de los cinco objetivos RGSS.

## Contrato de interfaz

- Un juego RGSS candidato usa `nativeMKXP` con un clic.
- Los controles de renderer, Ruby y parches viven bajo **Diagnóstico avanzado**.
- La UI muestra un estado real —sin certificar, candidato, fallo/informe fallido o certificado— y, cuando existe, fecha, build y fingerprint del helper.
- Los errores deben distinguir helper ausente, Ruby incorrecto, asset roto, plugin Windows incompatible, renderer y save.

## Plataformas

El soporte declarado de esta entrega es macOS sobre Apple Silicon. iOS, Intel y bundles universales pueden seguir compilando parcialmente en el proyecto, pero no se anuncian como plataformas jugables certificadas. La distribución fuera de Xcode requiere además firma válida, verificación Gatekeeper y, cuando haya credenciales, notarización y staple.
