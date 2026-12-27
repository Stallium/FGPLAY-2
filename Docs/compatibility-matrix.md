# Matriz de compatibilidad

## Alcance de esta entrega

La ruta de producción para juegos RGSS es `nativeMKXP`: una integración de `mkxp-z` compilada para macOS Apple Silicon.

El estado de compatibilidad no equivale a certificación:

- **Sin certificar**: no existe un perfil candidato reconocido o no hay pruebas vigentes.
- **Candidato**: el launcher ha reconocido el juego y ha aplicado un perfil inicial, pero todavía faltan evidencias o métricas.
- **Certificado**: existe un `GameCertificationReport` aprobado cuyos fingerprints siguen coincidiendo con el juego, perfil, helper y build de la app actuales.

Reconocer el nombre y los archivos de un juego solo puede producir el estado **candidato**. Nunca certifica automáticamente.

## Motores

| Motor | Backend normal | Runtime | Estado de integración | Alcance de certificación actual |
| --- | --- | --- | --- | --- |
| RPG Maker XP | `nativeMKXP` | `mkxp-z` arm64, Ruby 1.8 o 3.x según perfil | Integrado en el launcher, con configuración y parches en overlay | Los cinco juegos Pokémon tienen recorridos manuales satisfactorios; la certificación formal sigue pendiente |
| RPG Maker VX | `nativeMKXP` | `mkxp-z` arm64, Ruby 1.8 | Compilable y disponible para pruebas | Fuera de la certificación de esta entrega |
| RPG Maker VX Ace | `nativeMKXP` | `mkxp-z` arm64, Ruby 1.9 | Compilable y disponible para pruebas | Fuera de la certificación de esta entrega |
| RPG Maker MV | `htmlWebView` | `WKWebView` + puente `NWJSApi` | Shell HTML conservado | Fuera de la certificación de esta entrega |
| RPG Maker MZ | `htmlWebView` | `WKWebView` + puente `NWJSApi` | Shell HTML conservado | Fuera de la certificación de esta entrega |

## Perfiles candidatos de los cinco juegos

Estos valores son el punto de partida implementado. No constituyen resultados de rendimiento ni confirman que el recorrido jugable haya sido superado.

| Juego | `gameID` | `profileID` | Helper Ruby | Resolución | Objetivo | Renderer inicial | Estado de certificación |
| --- | --- | --- | --- | ---: | ---: | --- | --- |
| Pokémon Añil | `987C702A-313C-4771-BD13-638CF31B35D3` | `pokemon_anil` | Ruby 3.x (`ruby30`) | 512×384 | 60 FPS | Metal | Candidato A/B; pendiente de informe completo |
| Pokémon Iberia | `12331747-D3AB-450A-882B-5A2E03C45834` | `pokemon_iberia` | Ruby 1.8 (`ruby18`) | 640×480 | 40 FPS | Metal | Candidato; pendiente de informe completo |
| Pokémon Titán | `A6561B99-0CFE-4E66-ABBE-723A123E9F73` | `pokemon_titan` | Ruby 1.8 (`ruby18`) | 640×480 | 40 FPS | Metal; `mapOptimizer` solo como candidato medido | Candidato; pendiente de informe completo |
| Pokémon Ópalo | `6D22C85B-3132-4BDD-A5E5-289C2DD74F89` | `pokemon_opalo` | Ruby 1.8 (`ruby18`) | 640×480 | 40 FPS | Metal | Candidato; pendiente de informe completo |
| Pokémon Z | `580E7623-7994-41B1-9F2A-67411B3EAE8C` | `pokemon_z_standalone_parity` | Ruby 3.x (`ruby30`) | 512×384 | 60 FPS del motor | OpenGL efectivo, `standalone_parity` | Candidato; pendiente de informe completo |

Para Pokémon Z, el perfil y el payload de campaña persisten `preferMetalRenderer=false` y pacing `engineDefault`: representan la ruta efectiva OpenGL de `standalone_parity` y los 60 FPS definidos por el motor. Esta selección se basa en paridad con el standalone y no implica una comparación A/B Metal/OpenGL.

El overlay de Pokémon Z contiene dos parches dirigidos y versionados. `pokemon_z_legacy_proc_return_dispatch_v1` conserva la semántica de los callbacks de retorno de Ruby 1.8 bajo Ruby 3 únicamente en `Event`, `HandlerHash` y `EncounterModifier`; su regresión cubre continuación de cadenas, `exit_value` y repropagación de otros `LocalJumpError`. `pokemon_z_native_tilemap_scroll_v1` selecciona `SynchronizedTilemap` para evitar las reconstrucciones síncronas del bitmap al desplazar el mapa; su regresión verifica la selección del tilemap nativo, la ausencia del normalizador global anterior y el pacing presentado. Estos dos parches siguen siendo exclusivos de Pokémon Z.

Iberia, Titán y Ópalo tienen variantes equivalentes pero separadas: `pokemon_iberia_native_tilemap_scroll_v1`, `pokemon_titan_native_tilemap_scroll_v1` y `pokemon_opalo_native_tilemap_scroll_v1`. Los tres juegos comparten el mismo bloque `SynchronizedTilemap`, mientras sus versiones de `TilemapLoader` podían seleccionar `CustomTilemap` y reconstruir bitmaps Ruby durante el scroll. El parche acotado `pokemon_synchronized_static_autotile_sync_v2`, también usado por Z, corrige el proxy común para que los autotiles estáticos de un solo fotograma se entreguen al tilemap nativo igual que los animados; además omite los slots vacíos o `nil`, porque el setter nativo exige un bitmap válido. Sin él, assets válidos como `sendero.png` y `hierba.png` quedaban transparentes y exponían regiones negras. Para los mega-tilesets observados de Iberia y Titán, `pokemon_legacy_mega_tileset_direct_upload_v1` fija además `subImageFix=false`, de modo que ANGLE/Metal cargue directamente todos los segmentos del atlas en vez de redibujarlos mediante la textura temporal del workaround histórico. El helper añade una defensa independiente en `tilemap.vert`: la tabla de siete contadores de autotile solo se consulta dentro del área de autotiles y nunca para coordenadas de tiles regulares. Cada cambio queda limitado a los perfiles afectados, conserva Ruby/renderer/FPS y falla de forma explícita si la clase requerida no está disponible. Iberia conserva el prewarm inicial del tileset y Titán mantiene `mapOptimizer=false` para aislar el cambio. Añil no usa ese tilemap: su candidato `pokemon_anil_60fps_clock_match_v1` sincroniza conjuntamente el limitador nativo y `Graphics.frame_rate` a los 60 FPS originales, mantiene la velocidad física de carrera en 8 tiles/s y elimina lecturas de reloj y clamps redundantes del hot path. Estos cambios invalidan las evidencias anteriores y siguen siendo candidatos hasta superar el A/B jugable y la campaña completa.

Titán y Ópalo no deben migrar silenciosamente a Ruby 3.x en la ruta candidata. El fallback entre variantes puede servir para diagnóstico, pero un helper distinto invalida el fingerprint y no puede conservar una certificación anterior.

## Contrato de helpers

- Se empaquetan tres variantes: `ruby18`, `ruby19` y `ruby30`.
- El ejecutable se denomina `mkxp-z-arm64`; los Mach-O empaquetados deben ser realmente `arm64`.
- Las tres variantes se reconstruyen desde una instantánea de fuentes común y registran el mismo `sourceStamp` v2.
- El auditor estricto comprueba arquitectura, ejecutable declarado, dylibs, RPATH, SoundFont, probes de rendimiento y firma.
- Desarrollo admite firma ad hoc. Un paquete Release distribuible requiere una identidad **Developer ID Application**; notarización y staple dependen además de credenciales Apple válidas.

No se anuncia soporte Intel ni “universal”. `x86_64` queda fuera de alcance hasta reconstruir y probar todos los componentes para esa arquitectura.

### Estado del artefacto de distribución actual

La app `0.1.0 (1)` validada en `BuildArtifacts/Release` es thin `arm64`, incorpora los avisos de licencia de `mkxp-z` y supera la auditoría interna y `codesign --verify --deep --strict`. El ZIP tiene SHA-256 `e3ebe55f2fe12fa27cbac12e2346fb6005f6507c69f6ff70cc9ae61f36e022aa` y el DMG `4e77e08a9197c3e55b5799416e6315756f082acf85e48b46e2e1530761acfed2`. Esta build declara `Signature=adhoc`, `TeamIdentifier=not set` y no contiene ticket stapled, por lo que se publica únicamente como versión preliminar con esa limitación visible. El keychain no ofrece una identidad `Developer ID Application` utilizable ni credenciales de notarización; firma Developer ID, notarización, staple y Gatekeeper de distribución permanecen pendientes.

## Condiciones para certificar un juego

El `GameCertificationReport` debe incluir, como mínimo:

- tres arranques fríos y smoke automatizado aprobado;
- 20 minutos de prueba manual y los checkpoints de título, nueva partida o carga, nombre, mapa, movimiento, interacción, menú, combate o evento, audio, guardado y recarga;
- cuatro capturas o más;
- 10 minutos de gameplay estable con FPS efectivos ≥98 % del objetivo, p95 ≤125 % del presupuesto de frame, cero frames >100 ms, latencia visible p95 ≤2 frames y sin crecimiento sostenido de memoria ni regresión de espera activa;
- fingerprints completos del contenido del juego, perfil, helper y aplicación.

El cambio de scripts, assets relevantes, perfil, helper o build de la aplicación invalida el informe vigente. Hasta completar y aprobar estos informes, esta matriz no declara certificado ninguno de los cinco juegos.

### Ejecución reproducible de la automatización estricta

Después de reconstruir y empaquetar los helpers desde el `sourceStamp` actual, la campaña completa se ejecuta así:

```bash
CAMPAIGN_ID="$(uuidgen)"
CAMPAIGN_CREATED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
Scripts/rpgmr_certification_smoke.sh \
  --all \
  --runs 3 \
  --strict-certification \
  --campaign-id "$CAMPAIGN_ID" \
  --campaign-created-at "$CAMPAIGN_CREATED_AT" \
  --seed-saves "/ruta/a/copias-por-juego" \
  --app-bundle "BuildArtifacts/Release/FGplay 2.app" \
  --source-app-support "$HOME/Library/Application Support/RPGMakerRunner" \
  --report-root "BuildArtifacts/CertificationSmoke/strict-$(date -u +%Y%m%dT%H%M%SZ)"
```

`--seed-saves` recibe una raíz que contiene un subdirectorio por `gameID` cuando se ejecuta `--all`. Con un único `--game` también admite directamente la carpeta copiada de ese juego. `--source-app-support` solo permite localizar la biblioteca y hashear snapshots before/after como guard de inmutabilidad. Antes de cada arranque frío, el script valida que exista al menos un save reconocido y copia sus bytes a `Saves/<gameID>` dentro del Application Support temporal. El helper nunca recibe la ruta fuente: se rechazan symlinks y nodos especiales para impedir que el runtime salga del sandbox. Cada run registra hashes, tamaños y rutas relativas en `seed-saves.json`; la fuente no se modifica.

Los seeds solo sirven para llegar de forma reproducible a un mapa controlable. No sustituyen la prueba de save/reload del gameplay harness ni se incorporan al artefacto distribuible.

Cada una de las tres sesiones reserva al menos 600 segundos acumulados de gameplay estable dentro de `Scene_Map`, dentro de una ventana de medición explícita que excluye 90 segundos de arranque y calentamiento. Se añaden diez segundos de margen para que solo las ventanas de pacing completamente contenidas aporten a los 600 segundos. La duración exigible procede del contador monotónico del harness; las marcas UTC solo delimitan los eventos y nunca sustituyen ese reloj. El informe schema 7 deriva de la ejecución los contadores `>33/>50/>100 ms`, la latencia input-a-frame-presentado, RSS/CPU, crecimiento sostenido de memoria y la estrategia de espera del frame limiter. Además queda unido mediante SHA-256 a su seed schema 2, perfil, binding, launch ID, campaña, ventana e input raw. Los dos extremos de la misma ventana recortan escenas, pacing, input, esperas y muestras de proceso; ningún evento del warm-up o del cierre puede rescatar una medición incompleta. Los intervalos de carga o transición cortan los segmentos, se descuentan de los 600 segundos y sus ventanas se publican por separado. La duración del segmento continuo más largo se conserva como métrica adicional. En Iberia, Titán y Ópalo el robot alterna desplazamientos horizontales durante toda la ventana, incluyendo caminar y correr con Shift; el informe exige al menos 40 ACK visibles sin pérdidas en cada modo, distancia, inversiones de dirección, cobertura temporal y permanencia en el corredor de la seed. Tres pulsaciones aisladas o un resumen que no coincida con las líneas raw ya no pueden simular una prueba sostenida. El ensamblador rechaza schema anteriores, objetivos FPS incorrectos y valores `quality` que no coincidan con esos informes.

En packs modernos como Pokémon Añil, donde el hook genérico de escena no sobrevive al bucle personalizado del juego, el mismo informe puede declarar `movement_probe` como fuente de escena. Esta ruta solo infiere `Scene_Map` cuando la telemetría estructurada del `Game_Player` aporta `map > 0` y coordenadas reales; la prueba de movimiento sigue exigiendo dos coordenadas distintas y el origen queda expuesto en `gameplaySceneEvidenceSources`.

La validación rápida, que no sustituye la campaña, es:

```bash
ruby Scripts/rpgmr_smoke_report.rb --self-test
Scripts/rpgmr_pid_ownership.sh
bash -n Scripts/rpgmr_certification_smoke.sh
```

## Límites conocidos y honestos

- La integración de iOS sigue siendo compilable a nivel de proyecto, pero el runner RGSS nativo de esta entrega es para macOS Apple Silicon.
- Plugins o DLL de Windows sin equivalente en `mkxp-z` pueden requerir un parche específico o resultar incompatibles.
- MV/MZ, VX y VX Ace no forman parte del recorrido jugable obligatorio de esta entrega.
- El perfil candidato no garantiza por sí solo corrección visual, audio, input, guardado ni rendimiento; esas propiedades se prueban y se registran por juego.
