# Motor nativo de FGplay para iOS

La versión iOS vive en este mismo repositorio, pero aislada en targets y
carpetas propias. `RPGMakerRunnerIOS` comparte `PlayerCore` con macOS; la UI,
el puente C, el host UIKit/SDL y las dependencias compiladas para iOS no entran
en el target `AppleLauncher` de macOS.

## Arquitectura

- `Sources/IOSApp`: biblioteca, importación y reproductor SwiftUI.
- `Sources/IOSRuntimeKit`: ciclo de sesión, audio/lifecycle/input y puente Swift.
- `Sources/IOSMobileHost`: adaptadores de filesystem/sistema y shims UIKit.
- `ThirdParty/mkxp-z-apple-mobile`: motor RGSS, Ruby, SDL, ANGLE y OpenAL.
- `~/FGplay2Work/ios-engine`: binarios generados para FGplay 2, fuera del repositorio. `.build/ios-engine` (ignorado por Git) es el destino por defecto del bootstrap y el que lee Xcode en el target monolítico.
- `Patches/mkxp-z-apple-mobile-ios.patch`: cambios locales reproducibles del motor.

## Preparación reproducible

Requisitos: Xcode, XcodeGen, GitHub CLI autenticado, CMake, Autoconf,
Automake y pkg-config. Homebrew puede instalarlos con:

```sh
brew install xcodegen gh cmake autoconf automake libtool pkg-config
gh auth status
```

Construcción completa para simulador y dispositivo arm64, en las carpetas
propias de FGplay 2:

```sh
Scripts/dev/build-ios-deps.sh all
```

Llama a `Scripts/ios-engine/bootstrap-native-deps.sh` con
`RPGMR_IOS_ENGINE_WORKDIR=~/FGplay2Work/EngineBuild` (fuentes y objetos) y
`RPGMR_IOS_ENGINE_ARTIFACTS=~/FGplay2Work/ios-engine` (artefactos). Hay que construir
siempre `all`: `build.py` espera las fuentes de Ruby configuradas por la pasada de
dispositivo, que es la última. La carpeta de trabajo es solo de este repositorio: su
checkout de dependencias enlaza el motor de `ThirdParty/mkxp-z-apple-mobile`, así que
no la compartas con otra copia.

La primera ejecución descarga la receta de dependencias nativas (`empo-app`)
fijada al commit `ee52f743e514f76e02995b7903fc70b8a592b5fe`, obtiene la versión
oficial de ANGLE que fija esa receta y compila Ruby 1.8, Ruby 1.9, Ruby 3.1,
SDL2, OpenAL y el resto de bibliotecas con deployment target iOS 18. Tarda unos
10 minutos en este Mac. Los objetos finales se verifican con `vtool` antes de
aceptarse.

**Sin OpenSSL.** El bootstrap edita la receta de dependencias para no compilar OpenSSL
1.1.1w y configura Ruby 3.1 sin la extensión `openssl` (`Docs/FGPLAY2_OPENSSL_IOS.md`).
`--verify-only` falla si quedan `libssl.a`, `libcrypto.a`, `include/openssl` o
`Init_openssl`. `build.py` rechaza un `libruby.3.1-ext.a` con `openssl`, y
`build-bindings.py` rechaza cores sin `"openSSL": "none"` e imágenes con símbolos
OpenSSL.

El bootstrap aplica `Patches/mkxp-z-apple-mobile-ios.patch` sobre el submódulo
móvil. Por eso Git lo muestra como modificado después de preparar iOS; es el
estado local esperado y el parche versionado permite reproducirlo desde un
checkout limpio.

Comprobación rápida sin reconstruir:

```sh
Scripts/dev/build-ios-deps.sh all --verify-only
```

`Scripts/dev/build-ios-sim.sh` construye después los cores Ruby en
`~/FGplay2Work/core-sim-noopenssl` y la app de simulador con esos artefactos. Un core de
dispositivo usa las mismas opciones de `build.py` con `--platform iphoneos`. Ya no
existe el perfil `--openssl-cpuid`.

## Generar y validar el proyecto

El carácter `:` de la ruta del repositorio confunde los archivos de dependencias
de Swift cuando DerivedData se deja junto al checkout. Usa siempre una ruta
externa:

```sh
xcodegen generate --spec project.yml

xcodebuild test \
  -project FGplay.xcodeproj \
  -scheme RPGMakerRunnerIOS \
  -destination 'platform=iOS Simulator,name=iPhone 16,OS=18.4' \
  -derivedDataPath /tmp/RPGMRDerivedDataIOSTests

xcodebuild build \
  -project FGplay.xcodeproj \
  -scheme RPGMakerRunnerIOS \
  -destination 'generic/platform=iOS' \
  -derivedDataPath /tmp/RPGMRDerivedDataIOSDevice \
  CODE_SIGNING_ALLOWED=NO
```

El target de la app usa firma automática con el equipo `LW2LT28Z7R`. Para
ejecutarlo en un dispositivo físico, conecta y desbloquea el iPhone o iPad,
selecciónalo en Xcode y pulsa Run. Otro desarrollador debe sustituir ese equipo
por el suyo; `CODE_SIGNING_ALLOWED=NO` se usa únicamente para la comprobación
genérica de CI mostrada arriba.

## Perfiles certificados

| Perfil | Ruby nativo | Transformación | FPS fijados |
|---|---:|---|---:|
| Pokémon Z | 3.1 | legacy | 60 |
| Pokémon Añil | 3.1 | disabled | 60 |
| Pokémon Iberia | 1.8 | disabled | 40 |
| Pokémon Ópalo | 1.8 | disabled | 40 |
| Pokémon Titán | 1.8 | disabled | 40 |

Añil debe usar sintaxis estricta: el modo legacy transforma incorrectamente
sus argumentos `**options`. Su FPS también se fuerza desde el puente, de modo
que el error `false,,` de su `mkxp.json` no lo degrada silenciosamente a 40 FPS.

## Fixture RGSS y recursos

```sh
Scripts/ios-engine/make-rgss-fixture.sh
Scripts/ios-engine/assemble-assets.sh /tmp/Assets.bundle
```

El fixture crea un `Scripts.rxdata` Marshal+zlib real, una escena animada y un
WAV corto. Sirve para verificar RGSS1, render ANGLE/Metal, OpenAL, input y
pause/resume sin distribuir ningún juego comercial o fangame.
