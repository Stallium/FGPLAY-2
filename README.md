# FGplay 2

**FGplay** es un reproductor de fangames para iPhone, iPad y Mac. Importa la
carpeta de un juego hecho con **RPG Maker XP, VX o VX Ace** o con
**GameMaker 8** y juégalo con controles táctiles adaptados a cada juego, mando,
teclado y guardado de partidas.

FGplay es **gratuito**, sin anuncios ni compras, y es **software libre**
(GPL v3).

> [!IMPORTANT]
> FGplay solo trae «Lumbra», un juego corto de ejemplo hecho para la app. Los
> demás los pones tú: descárgalos solo desde las fuentes que indiquen sus
> creadores.

## Beta privada en TestFlight

FGplay 2 está en pruebas cerradas en iPhone y iPad mediante TestFlight. Para
apuntarte, escribe a [@FGplay_2 en X](https://x.com/FGplay_2).

## Comunidad y apoyo

- **Ayuda y privacidad:** [ayuda](https://stallium.github.io/FGPLAY-2/ayuda.html) y [privacidad](https://stallium.github.io/FGPLAY-2/privacidad.html)
- **Novedades, beta y avisos:** [x.com/FGplay_2](https://x.com/FGplay_2)
- **Apoya el proyecto:** [patreon.com/FGplay](https://www.patreon.com/FGplay)

FGplay seguirá siendo gratis. Las donaciones son voluntarias, no desbloquean
nada y ayudan a mantener el proyecto.

## Qué hace

- **Biblioteca** de juegos con portadas, búsqueda y orden. Importa carpetas y archivos `.zip`, `.rar` y `.7z`.
- **Controles táctiles automáticos**: FGplay analiza los scripts y eventos de cada juego y coloca solo los botones que el juego usa, alrededor de un botón OK grande y sin tapar la imagen. Se pueden ajustar a mano.
- **Mando y teclado** físicos, y teclado en pantalla para introducir nombres.
- **Motores**:
  - RPG Maker XP, VX y VX Ace con Ruby 1.8, 1.9 y 3.1, en sesiones aisladas;
  - GameMaker 8, con un motor propio;
  - mapas en perspectiva estilo Mode 7, con un renderizador propio.
- **Compatibilidad automática** con Pokémon Essentials y muchos de sus plugins.

## Compilar desde el código

Requisitos:
- un Mac con Apple Silicon;
- Xcode con los SDK de iOS 18 o posterior;
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) y Python 3.

```bash
git clone --recurse-submodules https://github.com/Stallium/FGPLAY-2.git
```

Los dos motores mkxp-z están en este mismo repositorio, en las ramas
`engine/mkxp-z-apple-mobile` y `engine/mkxp-z`, y se descargan como submódulos.

```bash
Scripts/dev/build-ios-deps.sh simulator
```

```bash
Scripts/dev/build-ios-sim.sh 1
```

El primer comando compila las dependencias nativas de iOS (Ruby, SDL, OpenAL,
FluidSynth, ANGLE…) sin OpenSSL. La primera vez tarda bastante. El segundo
compila la app para el simulador.

Para Mac, primero se compilan los tres motores y luego la app, con el esquema
`AppleLauncher` de `FGplay.xcodeproj`:

```bash
Scripts/build_mkxp_helpers.sh
```

Las pruebas se lanzan con `Scripts/dev/run-ios-tests.sh`,
`Scripts/dev/run-mac-tests.sh` y `Scripts/dev/run-engine-tests.py`. Más detalles
en [`Docs/COMPILAR_SESIONES_IOS.md`](Docs/COMPILAR_SESIONES_IOS.md) y en el
[índice de documentación](Docs/README.md).

La música y los sonidos de la app no están en este repositorio. Sin ellos
compila igual y funciona en silencio.

## Licencia

Copyright (C) 2026 Álvaro D. y los autores de FGplay ([`AUTHORS`](AUTHORS)).

FGplay es software libre: puedes redistribuirlo y modificarlo bajo la GNU GPL
versión 3 o posterior ([`LICENSE`](LICENSE)). Se distribuye **sin ninguna
garantía**.

[`LICENSING.md`](LICENSING.md) detalla qué licencia tiene cada parte del
repositorio. Por ejemplo, los motores mkxp-z son `GPL-2.0-or-later`, y la marca
FGplay (nombre, logotipo e iconos) no se licencia bajo la GPL. Los componentes
de terceros figuran en [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md).

## Aviso legal

FGplay es un proyecto independiente. No está afiliado, patrocinado ni aprobado
por:
- Nintendo, The Pokémon Company, Game Freak ni Creatures;
- Gotcha Gotcha Games ni KADOKAWA (RPG Maker);
- YoYo Games (GameMaker);
- los autores de los fangames mencionados.

Esas marcas pertenecen a sus titulares, y aquí sus nombres solo describen
compatibilidad técnica.

El repositorio y sus versiones no incluyen juegos, ROMs, RTP de terceros ni
recursos de Pokémon. No redistribuyas fangames mediante este proyecto.

## Informar de un problema

Durante la beta, escribe a [@FGplay_2 en X](https://x.com/FGplay_2). Incluye el
modelo del dispositivo, la versión de FGplay (Ajustes → Versión), el juego y los
pasos para reproducir el fallo, con una captura o un vídeo si puedes. No
adjuntes juegos ni recursos con copyright.
