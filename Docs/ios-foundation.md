# Base de desarrollo iOS

La versión iOS vive en el mismo repositorio que macOS, pero usa targets,
dependencias y fuentes separados. Esta base no ejecuta todavía juegos: su
objetivo es garantizar que el desarrollo móvil pueda comenzar sin introducir
dependencias iOS en el runtime estable de macOS.

## Baseline y targets

- Baseline macOS: `macos-stable-before-ios-20260714`.
- `AppleLauncher`: aplicación macOS y helpers mkxp-z existentes.
- `RPGMakerRunnerIOS`: aplicación SwiftUI para iPhone/iPad, mínimo iOS 16.
- `PlayerCore`: modelos, detección y perfiles XP compartidos.
- `IOSRuntimeKit`: contrato de sesión móvil, sin motor enlazado todavía.

`CompatibilityKit`, `HTMLRuntimeKit` y `RGSSRuntimeKit` son exclusivamente
macOS. De este modo, iOS no compila el host Ruby dinámico, `Process`, los
helpers.

## Motores separados

- `ThirdParty/mkxp-z` conserva el runtime macOS.
- `ThirdParty/mkxp-z-apple-mobile` fija el port iOS en un submódulo separado.

El submódulo móvil se ha añadido como fuente auditada, pero todavía no forma
parte del link del target. La integración estática de Ruby, SDL, ANGLE y audio
será el primer hito del desarrollo real.

## Comprobaciones locales

Regenera el proyecto después de modificar `project.yml`:

```bash
xcodegen generate
```

Compila iOS sin firma:

```bash
xcodebuild -quiet build \
  -project FGplay.xcodeproj \
  -scheme RPGMakerRunnerIOS \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO
```

Compila macOS sin empaquetar helpers cuando solo se necesita validar código:

```bash
RPGMR_SKIP_HELPER_EMBED=1 xcodebuild -quiet build \
  -project FGplay.xcodeproj \
  -scheme AppleLauncher \
  -destination 'platform=macOS,arch=arm64' \
  CODE_SIGNING_ALLOWED=NO
```

El flujo normal de macOS no define `RPGMR_SKIP_HELPER_EMBED`, por lo que el
empaquetado de sus helpers permanece sin cambios.

## Límite de esta base

La pantalla iOS enumera los cinco perfiles compartidos y el contrato de sesión
modela el estado `requiresRelaunch`. Importar juegos, renderizar, reproducir
audio y ejecutar Ruby están deliberadamente desactivados hasta comenzar la
fase de integración del motor.
