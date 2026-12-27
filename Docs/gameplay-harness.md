# Harness de gameplay nativeMKXP

`Scripts/rpgmr_gameplay_harness.sh` recorre dos lanzamientos reales de un juego mediante el helper nativo: una fase que debe crear o modificar un save y otra que debe relanzar y cargar desde la misma raíz aislada. Es independiente del smoke visual y **no certifica juegos** ni modifica `certificationState`.

macOS debe estar desbloqueado y permitir el control de teclado a la terminal o al agente que ejecuta el script. El preflight termina con código 78 y `interactive_session_locked` antes de crear un report root si la sesión está bloqueada. Si Accesibilidad impide activar el helper o dirigirle los eventos, `input-driver.log` y `execution.tsv` lo registran y el recorrido falla.

## Garantías y límites

- Lee la biblioteca existente para localizar el juego, pero crea un `library.json` externo dentro de un Application Support temporal.
- Ejecuta launcher y helper con `HOME`, `USERPROFILE`, `HOMEPATH`, `RPGMR_REAL_HOME`, `CFFIXED_USER_HOME`, `TMPDIR` y raíces XDG dentro del sandbox. Ningún fallback de compatibilidad recibe la ruta del HOME real.
- Mantiene `Saves/<gameID>` entre las fases `save` y `reload`; no escribe en los saves, diagnósticos o configuración reales.
- Compila y usa `rpgmr_hid_input.swift`; no usa el tap HID global ni una búsqueda por título de ventana. El gameplay automatizado normal solo publica `keyDown`/`keyUp` con `postToPid` después de verificar que el PID exacto es frontmost. Si otra aplicación conserva el foco durante 15 segundos, el driver devuelve 75 antes de crear eventos; el harness vuelve a validar ejecutable, padre y grupo del helper, solicita una activación exacta mediante System Events con deadline duro de tres segundos y reintenta la tecla una sola vez. La certificación estricta evita que los cambios de foco contaminen el render: revalida esas tres propiedades antes de cada input, usa `postToPid` en segundo plano y exige los mismos ACK visibles, correlación de movimiento y latencia. Cualquier rechazo, timeout o fallo cierra la prueba; la certificación manual posterior continúa exigiendo foreground real.
- Antes de lanzar una certificación estricta se buscan launchers y helpers de cualquier copia activa de `FGplay 2.app`. Si existe una sesión manual, el harness sale con estado 79 sin enviar `Quit`, TERM ni KILL; nunca cierra una partida del usuario para iniciar una prueba.
- Obtiene el PID autoritativo del evento `launch_orchestration` del `launchID` actual. Antes de conservarlo exige PID mayor que 1, proceso vivo, ejecutable `mkxp-z-arm64` dentro del `HELPER_ROOT`, padre launcher y grupo de procesos propio. Una sesión con cero o varios helpers falla de forma cerrada.
- Activa `RPGMR_CERTIFICATION_INPUT_PROBE=1`. Una llamada aceptada por el driver solo cuenta como intento: el informe exige `[[MKXPZ_INPUT_VISIBLE]]` con serial único en las fases `save` y `reload`. Mensajes genéricos o duplicados de compatibilidad Ruby no son ACK de input visible.
- Solicita el cierre normal de la app y exige que launcher, helper y miembros de su grupo desaparezcan. Conserva las raíces ya atribuidas aunque se reparenten, amplía ownership desde diagnostics antes del cierre y vuelve a comprobar el grupo después de TERM/KILL; nunca termina helpers ajenos por un `pgrep` global.
- Rechaza el inicio si el mismo bundle ya está abierto, porque la petición normal de salida por bundle ID no debe cerrar una sesión ajena.
- Antes, después de la fase save y al final toma snapshots con mtime, tamaño y SHA-256 de `library.json`, `Diagnostics/<gameID>.ndjson` y todo `Saves/<gameID>` en el Application Support fuente. Si la primera fase altera algo, cancela reload inmediatamente. Cualquier diferencia produce `external_state_modified`, queda detallada en el informe y nunca dispara una restauración automática.
- Calcula snapshots SHA-256 de artefactos de save reconocidos (`rxdata`, `rvdata`, `rvdata2`, `rpgsave`, `sav`, `save`) antes del recorrido, después de guardar, antes de relanzar y después de recargar; un archivo auxiliar cualquiera no puede producir un falso positivo.
- Evalúa telemetría de escena y audio contra el `launchID` correspondiente. Las cinco secuencias candidatas actuales exigen BGM y SE en `save`, y BGM en `reload`; texto no estructurado sobre audio no cuenta como reproducción aceptada.
- Exporta desde la propia app un seed schema 2 y exige que save/reload compartan UUID/fecha de campaña, versión/build, fingerprint y hashes de seed/perfil. El assembler solo acepta el informe si esa campaña coincide también con strict y manual.
- Una línea `checkpoint` solo registra que el harness llegó a esa acción. Nunca sustituye la telemetría de escena ni la evidencia del save.
- Durante el harness, un overlay temporal identifica `Guardar` por su etiqueta, lo preselecciona sin depender de `menuLastChoice` y bloquea cualquier comando `Salir`, `Cerrar Juego`, `Exit` o `Quit`. El informe exige el evento `action=preselect_save` y falla si el guard no actuó o tuvo que bloquear una salida.

Un `gameplay-report.json` verde prueba únicamente el recorrido descrito por la secuencia y sus artefactos. Es una entrada obligatoria de `GameCertificationReportAssembler`, pero no sustituye los 20 minutos manuales ni los 10 minutos automatizados sostenidos.

## Uso

Validar el harness, su compatibilidad con Bash 3.2, las cinco secuencias, el analizador y la compilación del driver HID:

```bash
Scripts/rpgmr_gameplay_harness.sh --self-test
```

Ejecutar un juego contra la app Release ya generada:

```bash
CAMPAIGN_ID="$(uuidgen)"
CAMPAIGN_CREATED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
Scripts/rpgmr_gameplay_harness.sh \
  --game "Pokemon Anil" \
  --campaign-id "$CAMPAIGN_ID" \
  --campaign-created-at "$CAMPAIGN_CREATED_AT" \
  --app-bundle "BuildArtifacts/Release/FGplay 2.app" \
  --report-root /tmp/RPGMR-Gameplay-Anil
```

Sembrar una copia de un save para ajustar una ruta de carga sin tocar el original:

```bash
Scripts/rpgmr_gameplay_harness.sh \
  --game 987C702A-313C-4771-BD13-638CF31B35D3 \
  --campaign-id "$CAMPAIGN_ID" \
  --campaign-created-at "$CAMPAIGN_CREATED_AT" \
  --seed-saves "/ruta/a/una/copia/de/saves" \
  --app-bundle "BuildArtifacts/Release/FGplay 2.app"
```

Aunque se siembre un save, el resultado exige que la fase `save` cambie realmente el snapshot y que esos bytes sigan presentes antes del relanzamiento. `--keep-sandbox` conserva el Application Support temporal para depuración; sin esa opción se elimina al terminar.

## Secuencias por juego

Las secuencias versionadas viven en `Scripts/gameplay_sequences/<gameID>.sequence`. Puede probarse una variante sin reemplazar la oficial mediante `--sequence PATH`, siempre junto a un único `--game`.

Formato, compatible con Bash 3 y deliberadamente simple:

```text
PHASE|ACTION|ARGUMENTS...
save|wait|10
save|key|return|0.15|1|0.20|3
save|checkpoint|save_requested
save|expect-scene|Scene_Map|required
save|expect-audio|bgm|required
reload|key|return|0.15|1|0.20|8
reload|checkpoint|reload_requested
reload|expect-scene|Scene_Map|required
```

Fases: `save`, `reload` o `both`.

Acciones:

- `wait|seconds` espera sin generar input;
- `key|name|hold|repeats|interval|postWait` usa el driver HID;
- `checkpoint|name` añade una marca al log de ejecución;
- `expect-scene|regex|required|optional` contrasta `scene=` con telemetría del launch ID correspondiente;
- `expect-audio|bgm|se|required|optional` contrasta eventos runtime de audio si están disponibles;
- `note|text` documenta la secuencia sin ejecutar acciones.

Cada secuencia debe contener input en ambas fases y los checkpoints `save_requested` y `reload_requested`. Las cinco secuencias incluidas son perfiles candidatos versionados: si un menú cambia, se ajusta solo la secuencia de ese juego y se repite el recorrido completo.

Entre `menu_requested` y `save_requested` no se admite navegación direccional. La primera tecla de esa ruta debe ser `return` o `enter`, que confirma la opción de guardado preseleccionada semánticamente por el overlay. El validador rechaza una secuencia que reintroduzca desplazamientos relativos capaces de alcanzar la opción de salida.

## Artefactos

Cada juego genera:

- `gameplay-report.json`: resultado estructurado, launch IDs, input, expectativas, saves, cierre y fallos;
- `diagnostics.ndjson`: copia aislada usada por el analizador;
- `execution.tsv`: acciones realmente ejecutadas y estado del driver;
- campos de input separados en el informe: intentos, eventos aceptados por el driver, seriales reconocidos por el runtime y fases reconocidas;
- `environment-roots.tsv`: HOME, HOME de compatibilidad, temporales y raíces XDG efectivamente preparados por fase;
- `shutdown.tsv`: cierre normal, salida de la app y huérfanos por fase;
- cuatro `saves-*.json`: rutas relativas, tamaños y SHA-256, nunca el contenido del save;
- `external-state-before.json` y `external-state-after.json`: guard read-only de biblioteca, diagnóstico y saves reales seleccionados;
- logs de proceso por fase y snapshot de la secuencia exacta.

El informe falla ante `external_state_modified`, launch IDs ausentes o reutilizados, input sin ACK visible en ambas fases, driver fallido, ownership de helper ambiguo, drops o discontinuidades de telemetría, END ausente/fallido, excepción runtime, escena o audio requeridos no observados, save sin cambios, pérdida del save antes del relanzamiento, save ausente después de recargar o cierre no cooperativo. Si el guard externo detecta una mutación, conserva hashes y entradas cambiadas para investigación, pero no toca ni restaura esos datos.
